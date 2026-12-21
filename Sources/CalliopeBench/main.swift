// calliope-bench : mini-benchmark du jalon J0, à lancer sur le Mac.
//
//   swift run calliope-bench system
//   swift run calliope-bench ollama --models gemma4:12b,mistral-small3.2:24b
//   swift run calliope-bench whisper --audio ~/Desktop/test.wav --models openai_whisper-large-v3-v20240930_turbo_632MB
//
// Les résultats (textes générés + tableau récapitulatif) sont écrits dans `bench-results/`.

import Foundation
import CalliopeCore
import LLMService
import STTService

let arguments = Array(CommandLine.arguments.dropFirst())
let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("bench-results", isDirectory: true)

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func format(_ value: Double?, _ digits: Int = 1) -> String {
    guard let value else { return "—" }
    return String(format: "%.\(digits)f", value)
}

func gigabytes(_ bytes: Int64) -> String {
    String(format: "%.1f Go", Double(bytes) / 1_073_741_824)
}

func write(_ text: String, to name: String) throws {
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    try text.write(to: outputDirectory.appendingPathComponent(name), atomically: true, encoding: .utf8)
}

// MARK: - Système

func printSystem() {
    let system = SystemInfo.current
    let recommendation = ModelRecommendation.forTier(system.memoryTier)
    print("RAM détectée : \(system.memoryGB) Go (palier « \(system.memoryTier.rawValue) »)")
    print("LLM recommandé : \(recommendation.llmModel) — à comparer avec : \(recommendation.llmAlternatives.joined(separator: ", "))")
    print("Whisper recommandé : \(recommendation.whisperModel)")
    print("Décharger Whisper après inactivité : \(recommendation.unloadWhisperWhenIdle ? "oui" : "non")")
}

// MARK: - Ollama

struct BenchPrompt {
    var id: String
    var prompt: PreparedPrompt
}

func benchPrompts() throws -> [BenchPrompt] {
    let library = TemplateStore(directory: repoRoot.appendingPathComponent("Templates")).load()
    let builder = PromptBuilder(library: library)
    let notes = try String(contentsOf: repoRoot.appendingPathComponent("Bench/notes-dictees.md"), encoding: .utf8)
    let group = try String(contentsOf: repoRoot.appendingPathComponent("Bench/groupe.txt"), encoding: .utf8)

    let structured = try builder.build(action: .structurer, selection: nil, document: notes)
    // Pour l'adaptation, on part d'une séance déjà structurée (le texte des notes suffit au test).
    let adapted = try builder.buildAdaptation(master: notes, groupName: "Groupe de soutien", groupDescription: group)
    let exercises = try builder.build(action: .exercices, selection: nil, document: "Monotype à partir des ciels de Turner et Constable.")
    return [
        BenchPrompt(id: "structurer", prompt: structured),
        BenchPrompt(id: "adapter", prompt: adapted),
        BenchPrompt(id: "exercices", prompt: exercises),
    ]
}

/// Résultat d'une tâche du benchmark.
struct BenchRun {
    var output = ""
    var thinking = ""
    var thinkingCharacters: Int { thinking.count }
    var firstToken: Double?
    var stats: OllamaGenerationStats?
    var timedOut = false
    /// Le modèle n'envoyait plus que des espaces ou des retours à la ligne.
    var blankLoop = false
    var error: String?
}

/// Nombre de fragments blancs consécutifs au-delà duquel on considère que le modèle boucle.
let blankLoopThreshold = 200

/// Compteurs partagés entre la génération et l'affichage de progression.
final class ProgressCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var visible = 0
    private var invisible = 0
    private var thinking = 0
    private var lastVisible = Date()

    func record(text: String) {
        lock.withLock {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                invisible += 1
            } else {
                visible += 1
                lastVisible = Date()
            }
        }
    }

    func recordThinking() { lock.withLock { thinking += 1 } }

    func snapshot() -> (visible: Int, invisible: Int, thinking: Int, silence: TimeInterval) {
        lock.withLock { (visible, invisible, thinking, Date().timeIntervalSince(lastVisible)) }
    }
}

/// Lance une génération en affichant le texte au fil de l'eau.
///
/// Toutes les 15 s sans texte visible, une ligne d'état indique ce qui arrive réellement
/// (réflexion du modèle, espaces, ou rien du tout) ; au-delà de `timeout`, la tâche est interrompue.
func runWithProgress(provider: OllamaProvider, request: LLMRequest, timeout: TimeInterval) async -> BenchRun {
    let counters = ProgressCounters()
    let start = Date()

    let generation = Task { () -> BenchRun in
        var run = BenchRun()
        var announcedThinking = false
        var consecutiveBlanks = 0
        do {
            eventLoop: for try await event in provider.streamEvents(request) {
                switch event {
                case let .thinking(text):
                    if !announcedThinking {
                        print("[le modèle réfléchit avant de répondre…]")
                        announcedThinking = true
                    }
                    run.thinking += text
                    counters.recordThinking()
                case let .text(text):
                    if run.firstToken == nil { run.firstToken = Date().timeIntervalSince(start) }
                    run.output += text
                    counters.record(text: text)
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        consecutiveBlanks += 1
                        if consecutiveBlanks >= blankLoopThreshold {
                            // Sortir de la boucle ferme la connexion : Ollama arrête de générer.
                            run.blankLoop = true
                            break eventLoop
                        }
                    } else {
                        consecutiveBlanks = 0
                    }
                    print(text, terminator: "")
                    fflush(stdout)
                case let .finished(finalStats):
                    run.stats = finalStats
                }
            }
        } catch {
            run.error = error.localizedDescription
        }
        return run
    }

    let watchdog = Task {
        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: 15_000_000_000)
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= timeout {
                generation.cancel()
                return true
            }
            let state = counters.snapshot()
            if state.silence >= 10 {
                print("\n[\(Int(elapsed)) s écoulées — \(Int(state.silence)) s sans texte visible ; fragments reçus : \(state.visible) visibles, \(state.invisible) blancs, \(state.thinking) de réflexion]")
                fflush(stdout)
            }
        }
        return false
    }

    var run = await generation.value
    watchdog.cancel()
    if (try? await watchdog.value) == true {
        run.timedOut = true
        run.error = nil
    }
    return run
}

func benchOllama() async throws {
    let provider = OllamaProvider(baseURL: URL(string: option("--url") ?? "http://127.0.0.1:11434")!, keepAlive: "5m")
    let installed: [LLMModelInfo]
    do {
        installed = try await provider.availableModels()
    } catch {
        print("Ollama ne répond pas : \(error.localizedDescription)")
        print("Lancez l'application Ollama (ou `ollama serve`) puis réessayez.")
        return
    }

    let recommendation = ModelRecommendation.forTier(SystemInfo.current.memoryTier)
    let requested = option("--models")?.split(separator: ",").map(String.init)
        ?? [recommendation.llmModel] + recommendation.llmAlternatives
    let installedNames = Set(installed.map(\.name))
    let models = requested.filter { name in
        let present = installedNames.contains(name) || installedNames.contains(name + ":latest")
        if !present {
            print("⚠︎ \(name) n'est pas installé : `ollama pull \(name)` (vérifiez la taille sur ollama.com avant).")
        }
        return present
    }
    guard !models.isEmpty else { return }

    let prompts = try benchPrompts()
    // Garde-fous : un modèle qui boucle (espaces invisibles, répétitions) ne doit pas bloquer le test.
    // Les tokens de réflexion comptent dans la limite : gemma4 en produit 1 000 à 2 500 par tâche.
    let maxTokens = option("--max-tokens").flatMap(Int.init) ?? 5000
    let timeout = option("--timeout").flatMap(Double.init) ?? 600
    let thinking: Bool?
    switch option("--think") {
    case "off": thinking = false
    case "on": thinking = true
    default: thinking = nil
    }
    let thinkingLabel = thinking.map { $0 ? "réflexion activée" : "réflexion désactivée" } ?? "réflexion : défaut du modèle"
    let fileSuffix = thinking.map { $0 ? "-reflexion" : "-sans-reflexion" } ?? ""
    print("Limites par tâche : \(maxTokens) tokens, \(Int(timeout)) s (options --max-tokens et --timeout) ; \(thinkingLabel) (option --think on|off).")

    var table = """
    | Modèle | Tâche | Fin | Chargement (s) | 1er token (s) | Génération (tok/s) | Lecture prompt (tok/s) | Tokens produits | Réflexion (caractères) | Mémoire (GPU) |
    |---|---|---|---|---|---|---|---|---|---|

    """

    for model in models {
        print("\n=== \(model) ===")
        for (index, bench) in prompts.enumerated() {
            print("\n--- \(bench.id) ---")
            let request = bench.prompt.request(model: model, contextLength: 8192, maxOutputTokens: maxTokens, thinking: thinking)
            let run = await runWithProgress(provider: provider, request: request, timeout: timeout)
            let ending: String
            if run.blankLoop {
                ending = "⚠︎ boucle d'espaces"
            } else if run.timedOut {
                ending = "⚠︎ délai dépassé"
            } else if run.stats?.stoppedAtTokenLimit == true {
                ending = "⚠︎ limite de tokens"
            } else if let error = run.error {
                ending = "⚠︎ erreur : \(error)"
            } else {
                ending = "normale"
            }
            print("\n[\(bench.id) : fin \(ending)]\n")
            let memory = (try? await provider.loadedModels())?.first { $0.name.hasPrefix(model) }
            let memoryText = memory.map { "\(gigabytes($0.sizeBytes)) (\(gigabytes($0.gpuBytes)))" } ?? "—"
            table += "| \(model) | \(bench.id) | \(ending) | \(index == 0 ? format(run.stats?.loadDuration) : "—") | \(format(run.firstToken)) | \(format(run.stats?.outputTokensPerSecond)) | \(format(run.stats?.promptTokensPerSecond, 0)) | \(run.stats?.outputTokens.map(String.init) ?? "—") | \(run.thinkingCharacters) | \(memoryText) |\n"
            let fileName = "ollama-\(model.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_"))-\(bench.id)\(fileSuffix).md"
            var content = "# \(model) — \(bench.id)\n\nFin : \(ending)\n\n\(run.output)\n"
            if !run.thinking.isEmpty {
                content += "\n---\n\n## Réflexion du modèle (hors réponse)\n\n\(run.thinking)\n"
            }
            try write(content, to: fileName)
        }
    }

    // Un fichier par lancement (horodaté) pour ne pas écraser les comparaisons précédentes,
    // plus `ollama-resume.md` qui contient toujours le dernier lancement.
    let stamp = DateFormatter()
    stamp.dateFormat = "yyyyMMdd-HHmmss"
    let summary = "# Benchmark Ollama\n\nRAM : \(SystemInfo.current.memoryGB) Go ; \(thinkingLabel) ; limite \(maxTokens) tokens\n\n" + table
    try write(summary, to: "ollama-resume-\(stamp.string(from: Date()))\(fileSuffix).md")
    try write(summary, to: "ollama-resume.md")
    print(table)
    print("Textes générés et résumé dans \(outputDirectory.path) — relisez-les pour juger la qualité du français.")
}

// MARK: - Whisper

#if os(macOS)
/// Mémoire physique utilisée par le processus (empreinte, comme dans le Moniteur d'activité).
func processFootprintBytes() -> Int64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
}

func benchWhisper() async throws {
    guard let audioPath = option("--audio") else {
        print("Indiquez un enregistrement : --audio chemin/vers/dictee.wav (ou .m4a)")
        print("Astuce : enregistrez 30 à 60 s de dictée avec Dictaphone, en citant quelques mots techniques.")
        return
    }
    let recommendation = ModelRecommendation.forTier(SystemInfo.current.memoryTier)
    let models = option("--models")?.split(separator: ",").map(String.init) ?? [recommendation.whisperModel]
    let samples = try WhisperKitTranscriber.loadAudioFile(atPath: (audioPath as NSString).expandingTildeInPath)
    let duration = Double(samples.count) / 16_000
    print("Audio : \(format(duration)) s")

    var table = """
    | Modèle | Chargement (s) | Rechargement (s) | Transcription (s) | Vitesse (× temps réel) | Mémoire du processus |
    |---|---|---|---|---|---|

    """
    var transcripts = ""
    for model in models {
        print("\n=== \(model) === (téléchargement au premier lancement)")
        let transcriber = WhisperKitTranscriber(configuration: .init(
            model: model,
            language: "fr",
            vocabulary: AppSettings.defaultWhisperVocabulary,
            downloadBase: AppPaths.standard.whisperModelsDirectory,
            unloadAfter: nil
        ))
        let loadStart = Date()
        try await transcriber.prepare()
        let loadTime = Date().timeIntervalSince(loadStart)
        let start = Date()
        let text = try await transcriber.transcribe(samples)
        let elapsed = Date().timeIntervalSince(start)
        let memory = processFootprintBytes()
        await transcriber.unload()
        print(text)
        // Rechargement à chaud : c'est l'attente qu'on subit si Whisper a été déchargé après inactivité.
        print("Mesure du rechargement…")
        let reloadStart = Date()
        try await transcriber.prepare()
        let reloadTime = Date().timeIntervalSince(reloadStart)
        await transcriber.unload()
        table += "| \(model) | \(format(loadTime)) | \(format(reloadTime)) | \(format(elapsed)) | \(format(duration / max(elapsed, 0.001))) | \(gigabytes(memory)) |\n"
        transcripts += "## \(model)\n\n\(text)\n\n"
    }
    try write("# Benchmark Whisper\n\nAudio : \(format(duration)) s\n\n" + table + "\n" + transcripts, to: "whisper-resume.md")
    print(table)
}
#endif

// MARK: - Point d'entrée

switch arguments.first {
case "system":
    printSystem()
case "ollama":
    printSystem()
    try await benchOllama()
case "whisper":
    #if os(macOS)
    try await benchWhisper()
    #else
    print("Le benchmark Whisper nécessite macOS.")
    #endif
default:
    print("""
    Usage :
      swift run calliope-bench system
      swift run calliope-bench ollama [--models a,b,c] [--url http://127.0.0.1:11434] [--max-tokens 5000] [--timeout 600] [--think on|off]
      swift run calliope-bench whisper --audio fichier.wav [--models m1,m2]
    """)
}
