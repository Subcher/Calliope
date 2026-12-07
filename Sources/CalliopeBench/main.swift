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
    var table = """
    | Modèle | Tâche | Chargement (s) | 1er token (s) | Génération (tok/s) | Lecture prompt (tok/s) | Tokens produits | Mémoire |
    |---|---|---|---|---|---|---|---|

    """

    for model in models {
        print("\n=== \(model) ===")
        for (index, bench) in prompts.enumerated() {
            let request = bench.prompt.request(model: model, contextLength: 8192)
            let start = Date()
            var firstToken: Double?
            var output = ""
            var stats: OllamaGenerationStats?
            for try await event in provider.streamEvents(request) {
                switch event {
                case let .text(text):
                    if firstToken == nil { firstToken = Date().timeIntervalSince(start) }
                    output += text
                    print(text, terminator: "")
                    fflush(stdout)
                case let .finished(finalStats):
                    stats = finalStats
                }
            }
            print("\n")
            let memory = (try? await provider.loadedModels())?.first { $0.name.hasPrefix(model) }
            table += "| \(model) | \(bench.id) | \(index == 0 ? format(stats?.loadDuration) : "—") | \(format(firstToken)) | \(format(stats?.outputTokensPerSecond)) | \(format(stats?.promptTokensPerSecond, 0)) | \(stats?.outputTokens.map(String.init) ?? "—") | \(memory.map { gigabytes($0.sizeBytes) } ?? "—") |\n"
            let fileName = "ollama-\(model.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_"))-\(bench.id).md"
            try write("# \(model) — \(bench.id)\n\n\(output)\n", to: fileName)
        }
    }

    try write("# Benchmark Ollama\n\nRAM : \(SystemInfo.current.memoryGB) Go\n\n" + table, to: "ollama-resume.md")
    print(table)
    print("Textes générés et résumé dans \(outputDirectory.path) — relisez-les pour juger la qualité du français.")
}

// MARK: - Whisper

#if canImport(WhisperKit)
import WhisperKit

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
    let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: (audioPath as NSString).expandingTildeInPath)
    let duration = Double(samples.count) / 16_000
    print("Audio : \(format(duration)) s")

    var table = """
    | Modèle | Chargement (s) | Transcription (s) | Vitesse (× temps réel) | Mémoire du processus |
    |---|---|---|---|---|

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
        table += "| \(model) | \(format(loadTime)) | \(format(elapsed)) | \(format(duration / max(elapsed, 0.001))) | \(gigabytes(memory)) |\n"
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
    #if canImport(WhisperKit)
    try await benchWhisper()
    #else
    print("Le benchmark Whisper nécessite macOS.")
    #endif
default:
    print("""
    Usage :
      swift run calliope-bench system
      swift run calliope-bench ollama [--models a,b,c] [--url http://127.0.0.1:11434]
      swift run calliope-bench whisper --audio fichier.wav [--models m1,m2]
    """)
}
