#if os(macOS)
import AppKit
import Observation
import CalliopeCore
import LevelService
import LLMService
import Persistence
import SwiftData
import STTService

/// État partagé de l'application : réglages, modèle de langage, templates, dictée.
///
/// Tout est sur le thread principal (`@MainActor`) ; les traitements lourds (génération,
/// transcription) tournent dans leurs propres tâches et ne bloquent jamais l'interface.
@MainActor
@Observable
final class AppModel {
    let paths = AppPaths.standard
    let system = SystemInfo.current

    var settings: AppSettings {
        didSet { settingsDidChange(from: oldValue) }
    }

    private(set) var templates: TemplateLibrary
    private(set) var provider: OllamaProvider
    /// Programmes scolaires disponibles, par cycle.
    private(set) var programs: [Int: SchoolProgram]
    private(set) var installedModels: [LLMModelInfo] = []
    /// Message si Ollama ne répond pas (affiché dans le panneau et les réglages).
    private(set) var ollamaProblem: String?
    /// Calliope a-t-il l'autorisation « Accessibilité » (touche fn partout, collage dans les autres apps) ?
    private(set) var accessibilityTrusted = false

    let editor: EditorProxy
    let assistant: AssistantModel
    let adaptation = AdaptationModel()
    let structuring = StructuringModel()
    /// Séquence de la séance affichée, donnée à l'assistant.
    var seanceContext: SeanceContext?
    let transcriber: WhisperKitTranscriber
    let dictation: DictationController
    /// Bulle et reformulation des remarques de bulletin, par-dessus les autres apps.
    let bulletins = BulletinAssistant()
    let updates = UpdateModel()
    let setup = SetupModel()
    private(set) var isOllamaRunning = false

    @ObservationIgnored private let fnMonitor: FnKeyMonitor
    @ObservationIgnored private var trustPolling: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init() {
        let paths = AppPaths.standard
        let system = SystemInfo.current
        let settings = paths.loadSettings()
        self.settings = settings
        EditorFont.registerBundledFonts()

        // Recopie les templates par défaut manquants (sans écraser ceux modifiés par l'utilisateur).
        let templatesDirectory = settings.templatesDirectory ?? paths.defaultTemplatesDirectory
        let store = TemplateStore(directory: templatesDirectory)
        if let seed = TemplateStore.defaultSeedDirectory() {
            _ = try? store.seedMissingTemplates(from: seed)
        }
        templates = store.load()
        let programStore = ProgramStore(corrections: paths.programsDirectory)
        programs = Dictionary(uniqueKeysWithValues: [3, 4].compactMap { cycle in programStore.load(cycle: cycle).map { (cycle, $0) } })

        provider = OllamaProvider(baseURL: settings.ollamaBaseURL, keepAlive: settings.llmKeepAlive)
        let transcriber = WhisperKitTranscriber(configuration: Self.whisperConfiguration(settings, system: system, paths: paths))
        self.transcriber = transcriber
        let editor = EditorProxy()
        self.editor = editor
        assistant = AssistantModel()
        fnMonitor = FnKeyMonitor()
        dictation = DictationController(transcriber: transcriber, editor: editor)
    }

    /// Lancement : préchargement de Whisper, liste des modèles, touche fn.
    func start(container: ModelContainer) {
        guard !started else { return }
        started = true
        dictation.isModelDownloaded = { [weak self] in self?.isDictationModelDownloaded ?? false }
        if isDictationModelDownloaded { dictation.preloadModel() }
        Task { await setup.checkAtLaunch(self) }
        updates.start { [weak self] in self?.settings.checksForUpdates ?? false }
        configureHotkey()
        bulletins.start(app: self, container: container)
        // Liste des polices préparée d'avance : la première sélection de texte n'attend pas.
        Task {
            try? await Task.sleep(for: .seconds(3))
            _ = EditorFont.others
        }
    }

    // MARK: Modèle de langage

    var llmModel: String { settings.effectiveLLMModel(for: system) }

    func promptBuilder(in store: ModelContext) -> PromptBuilder {
        PromptBuilder(
            library: templates, context: seanceContext, references: ReferenceArtistique.notebook(in: store),
            program: seanceContext.flatMap { programs[$0.cycle] }
        )
    }

    /// Le modèle travaille déjà (assistant, séquence, adaptation ou bulletin) : une demande à la fois.
    var isBusy: Bool { assistant.isRunning || adaptation.isRunning || structuring.isRunning || bulletins.isWriting }

    var isModelInstalled: Bool {
        installedModels.contains { $0.name == llmModel || $0.name == llmModel + ":latest" }
    }

    func refreshModels() async {
        do {
            installedModels = try await provider.availableModels()
            isOllamaRunning = true
            ollamaProblem = isModelInstalled ? nil : LLMError.modelNotFound(llmModel).localizedDescription
        } catch {
            installedModels = []
            isOllamaRunning = false
            ollamaProblem = error.localizedDescription
        }
    }

    /// Libellé d'une action : titre du template s'il existe, sinon libellé par défaut.
    func label(for action: LLMAction) -> String {
        templates.templates[action.templateID]?.title ?? action.defaultLabel
    }

    func runAssistant(_ action: LLMAction, in store: ModelContext) {
        let settings = self.settings
        let model = llmModel
        assistant.run(
            action: action,
            label: label(for: action),
            document: editor.text,
            selectedRange: editor.selectedRange,
            instruction: assistant.instruction,
            builder: promptBuilder(in: store),
            provider: provider,
            request: { prepared in
                prepared.request(
                    model: model,
                    contextLength: settings.llmContextLength,
                    maxOutputTokens: settings.llmMaxOutputTokens,
                    thinking: settings.llmThinking
                )
            }
        )
    }

    // MARK: Séquences

    /// Écrit le plan de la séquence, puis les séances choisies. Renvoie un message si c'est impossible.
    func structure(_ sequence: SequenceCours, seances: [Seance], in store: ModelContext) -> String? {
        guard !isBusy else { return "Calliope écrit déjà un texte. Attendez la fin, puis recommencez." }
        guard let overview = sequence.orderedSeances.first?.context else { return nil }
        var builder = promptBuilder(in: store)
        let program = programs[sequence.cycle]
        builder.program = program
        let notes = sequence.orderedSeances.filter(\.hasText).compactMap { seance in
            seance.number.map { (number: $0, title: seance.title, text: seance.content) }
        }
        var offered = program?.offeredQuestions(selected: sequence.programQuestions, notion: sequence.notion, theme: sequence.theme) ?? []
        var chosen: [Int: ProgramChoice] = [:]
        for seance in sequence.orderedSeances {
            if let number = seance.number, !seance.programChoice.isEmpty { chosen[number] = seance.programChoice }
        }
        // Un questionnement choisi pour une séance doit être décrit à l'IA, même s'il n'est pas coché ici.
        let imposed = Set(chosen.values.flatMap(\.questions)).subtracting(offered.map(\.id))
        offered += program?.questions.filter { imposed.contains($0.id) } ?? []
        let others = (try? store.fetch(FetchDescriptor<SequenceCours>())) ?? []
        let covered = program.map { Set($0.coverage(in: others, cycle: sequence.cycle, except: sequence).keys) } ?? []
        let plan: PreparedPrompt
        do {
            plan = try builder.buildPlan(sequence: overview, notes: notes, questions: offered, chosen: chosen, covered: covered)
        } catch {
            return error.localizedDescription
        }
        let jobs = seances.compactMap { seance in
            seance.context.map { StructuringModel.Job(seanceID: seance.id, context: $0, text: seance.content) }
        }
        let settings = self.settings, model = llmModel
        structuring.start(
            sequenceID: sequence.id, jobs: jobs, plan: plan, program: program, offeredQuestions: offered.map(\.id),
            prompt: { [builder] job, plan in
                var builder = builder
                builder.context = job.context
                return try builder.buildSeance(plan: plan, text: job.text)
            },
            provider: provider,
            request: { prompt, isPlan in
                // La réflexion sert au plan, où se joue la progression ; les séances le suivent.
                prompt.request(
                    model: model, contextLength: settings.llmContextLength,
                    maxOutputTokens: settings.llmMaxOutputTokens, thinking: isPlan ? settings.llmThinking : false
                )
            },
            store: store
        )
        return nil
    }

    // MARK: Programme scolaire

    private var programStore: ProgramStore { ProgramStore(corrections: paths.programsDirectory) }

    func isProgramCorrected(cycle: Int) -> Bool { programStore.isCorrected(cycle: cycle) }

    func saveProgram(_ program: SchoolProgram, cycle: Int) throws {
        let original = programStore.official(cycle: cycle) ?? program
        try programStore.save(program.restoringEmptyPassages(from: original), cycle: cycle)
        programs[cycle] = programStore.load(cycle: cycle)
    }

    func resetProgram(cycle: Int) throws {
        try programStore.reset(cycle: cycle)
        programs[cycle] = programStore.load(cycle: cycle)
    }

    // MARK: Groupes de niveau

    /// Écrit une version de chaque séance pour son groupe, l'une après l'autre.
    func adapt(_ targets: [(Seance, GroupeNiveau)], in store: ModelContext) {
        guard !isBusy else { return }
        let jobs = targets.map { seance, group in
            AdaptationModel.Job(
                seanceID: seance.id,
                seanceLabel: seance.label,
                master: seance.content,
                group: group.asDescription,
                context: seance.context,
                previous: seance.variante(for: group).map { ContentFingerprint($0.content) }
            )
        }
        let provider = self.provider, templates = self.templates, model = llmModel, settings = self.settings
        let references = ReferenceArtistique.notebook(in: store)
        adaptation.start(jobs, adapter: { context in
            VariantAdapter(
                llm: provider, library: templates, model: model,
                contextLength: settings.llmContextLength,
                maxOutputTokens: settings.llmMaxOutputTokens,
                thinking: settings.adaptationThinking ? settings.llmThinking : false,
                context: context,
                references: references
            )
        }, store: store)
    }

    // MARK: Templates

    var templatesDirectory: URL { settings.templatesDirectory ?? paths.defaultTemplatesDirectory }

    func reloadTemplates() {
        templates = TemplateStore(directory: templatesDirectory).load()
    }

    // MARK: Dictée partout (touche fn)

    func configureHotkey() {
        trustPolling?.cancel()
        trustPolling = nil
        fnMonitor.onInput = { [weak self] input in
            self?.dictation.handleKey(input)
        }
        fnMonitor.onEscape = { [weak self] in
            self?.dictation.cancelIfListening()
        }
        if settings.dictationHotkeyEnabled { fnMonitor.start() } else { fnMonitor.stop() }
        accessibilityTrusted = PasteInserter.isTrusted
        guard !accessibilityTrusted else { return }
        // Sans l'autorisation Accessibilité, macOS ne transmet pas les touches des autres apps.
        // On vérifie régulièrement et on réinstalle la surveillance dès qu'elle est accordée.
        trustPolling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if PasteInserter.isTrusted {
                    self.accessibilityTrusted = true
                    if self.settings.dictationHotkeyEnabled { self.fnMonitor.start() }
                    self.bulletins.settingsDidChange()
                    return
                }
            }
        }
    }

    /// Bouton « Autoriser… » : efface l'éventuelle autorisation d'une ancienne version de l'app,
    /// puis la redemande pour celle-ci.
    func requestAccessibility() {
        Task {
            if !PasteInserter.isTrusted { await PasteInserter.resetTrust() }
            PasteInserter.requestTrust()
            PasteInserter.openAccessibilitySettings()
            configureHotkey()
        }
    }

    // MARK: Réglages

    private var whisperSettings: WhisperKitTranscriber.Configuration {
        Self.whisperConfiguration(settings, system: system, paths: paths)
    }

    var isDictationModelDownloaded: Bool { WhisperKitTranscriber.isDownloaded(whisperSettings) }

    var dictationModelSize: String { whisperSettings.model.contains("632MB") ? "environ 630 Mo" : "environ 1,6 Go" }

    static func whisperConfiguration(_ settings: AppSettings, system: SystemInfo, paths: AppPaths) -> WhisperKitTranscriber.Configuration {
        WhisperKitTranscriber.Configuration(
            model: settings.effectiveWhisperModel(for: system),
            language: settings.whisperLanguage,
            vocabulary: settings.whisperVocabulary,
            downloadBase: paths.whisperModelsDirectory,
            unloadAfter: settings.effectiveWhisperUnloadDelay(for: system).map { .seconds($0) }
        )
    }

    private func settingsDidChange(from old: AppSettings) {
        do {
            try paths.save(settings)
        } catch {
            NSLog("Calliope : réglages non enregistrés : \(error.localizedDescription)")
        }
        if old.ollamaBaseURL != settings.ollamaBaseURL || old.llmKeepAlive != settings.llmKeepAlive {
            provider = OllamaProvider(baseURL: settings.ollamaBaseURL, keepAlive: settings.llmKeepAlive)
            Task { await refreshModels() }
        }
        if old.llmModel != settings.llmModel {
            Task { await refreshModels() }
        }
        if old.templatesDirectory != settings.templatesDirectory {
            reloadTemplates()
        }
        let newWhisper = Self.whisperConfiguration(settings, system: system, paths: paths)
        if newWhisper != Self.whisperConfiguration(old, system: system, paths: paths) {
            let transcriber = self.transcriber
            Task { await transcriber.update(newWhisper) }
        }
        if old.dictationHotkeyEnabled != settings.dictationHotkeyEnabled {
            configureHotkey()
        }
        if old.bubbleEnabled != settings.bubbleEnabled || old.selectionButtonEnabled != settings.selectionButtonEnabled {
            bulletins.settingsDidChange()
        }
    }
}
#endif
