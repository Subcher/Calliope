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
    private(set) var installedModels: [LLMModelInfo] = []
    /// Message si Ollama ne répond pas (affiché dans le panneau et les réglages).
    private(set) var ollamaProblem: String?
    /// Calliope a-t-il l'autorisation « Accessibilité » (touche fn partout, collage dans les autres apps) ?
    private(set) var accessibilityTrusted = false

    let editor: EditorProxy
    let assistant: AssistantModel
    let adaptation = AdaptationModel()
    /// Séquence de la séance affichée, donnée à l'assistant.
    var seanceContext: SeanceContext?
    let transcriber: WhisperKitTranscriber
    let dictation: DictationController
    /// Bulle et reformulation des remarques de bulletin, par-dessus les autres apps.
    let bulletins = BulletinAssistant()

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
        dictation.preloadModel()
        Task { await refreshModels() }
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
        PromptBuilder(library: templates, context: seanceContext, references: ReferenceArtistique.notebook(in: store))
    }

    /// Le modèle travaille déjà (assistant, adaptation ou bulletin) : une demande à la fois.
    var isBusy: Bool { assistant.isRunning || adaptation.isRunning || bulletins.isWriting }

    func refreshModels() async {
        do {
            installedModels = try await provider.availableModels()
            ollamaProblem = nil
            if !installedModels.isEmpty,
               !installedModels.contains(where: { $0.name == llmModel || $0.name == llmModel + ":latest" }) {
                ollamaProblem = LLMError.modelNotFound(llmModel).localizedDescription
            }
        } catch {
            installedModels = []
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
