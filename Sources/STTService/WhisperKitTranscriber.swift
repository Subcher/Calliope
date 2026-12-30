#if canImport(WhisperKit)
import Foundation
import WhisperKit

/// Reconnaissance vocale locale avec WhisperKit (Core ML, Neural Engine / GPU d'Apple Silicon).
///
/// - Le modèle est téléchargé au premier usage depuis Hugging Face (`argmaxinc/whisperkit-coreml`)
///   dans `~/Library/Application Support/Calliope/WhisperModels`, puis réutilisé hors ligne.
/// - Si `unloadAfter` est défini, le modèle est déchargé après cette durée d'inactivité
///   pour libérer la mémoire (utile avec 8 ou 16 Go de RAM).
public actor WhisperKitTranscriber: SpeechToText {
    public struct Configuration: Sendable, Equatable {
        public var model: String
        public var language: String
        public var vocabulary: String
        public var downloadBase: URL
        /// Délai d'inactivité avant déchargement ; `nil` = garder en mémoire.
        public var unloadAfter: Duration?

        public init(model: String, language: String, vocabulary: String, downloadBase: URL, unloadAfter: Duration?) {
            self.model = model
            self.language = language
            self.vocabulary = vocabulary
            self.downloadBase = downloadBase
            self.unloadAfter = unloadAfter
        }
    }

    public private(set) var configuration: Configuration
    private var whisper: WhisperKit?
    private var loadingTask: Task<WhisperKit, Error>?
    private var idleTask: Task<Void, Never>?

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    public var isLoaded: Bool { whisper != nil }

    /// Change le modèle, la langue ou le vocabulaire. Un changement de modèle décharge l'ancien.
    public func update(_ newConfiguration: Configuration) async {
        let modelChanged = newConfiguration.model != configuration.model
        configuration = newConfiguration
        if modelChanged { await unload() }
    }

    public func prepare() async throws {
        _ = try await loadedPipeline()
        scheduleIdleUnload()
    }

    public func transcribe(_ samples: [Float]) async throws -> String {
        idleTask?.cancel()
        defer { scheduleIdleUnload() }
        guard !samples.isEmpty else { return "" }
        let whisper = try await loadedPipeline()

        var promptTokens: [Int]?
        if let prompt = WhisperPrompt.build(vocabulary: configuration.vocabulary),
           let tokenizer = whisper.tokenizer {
            // Même traitement que la CLI officielle : espace initiale, sans tokens spéciaux.
            promptTokens = tokenizer.encode(text: " " + prompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: configuration.language,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            promptTokens: promptTokens,
            chunkingStrategy: .vad
        )
        do {
            let results = try await whisper.transcribe(audioArray: samples, decodeOptions: options)
            let text = results.map(\.text).joined(separator: " ")
            return TranscriptCleaner.clean(text)
        } catch {
            throw SpeechToTextError.transcriptionFailed(error.localizedDescription)
        }
    }

    public func unload() async {
        idleTask?.cancel()
        idleTask = nil
        loadingTask?.cancel()
        loadingTask = nil
        if let whisper {
            await whisper.unloadModels()
        }
        whisper = nil
    }

    /// Charge un fichier audio (wav, m4a, mp3…) en échantillons 16 kHz mono.
    public static func loadAudioFile(atPath path: String) throws -> [Float] {
        try AudioProcessor.loadAudioAsFloatArray(fromPath: path)
    }

    /// Le modèle est-il déjà sur ce Mac ? Sinon, `prepare()` le télécharge.
    public static func isDownloaded(_ configuration: Configuration) -> Bool {
        cachedModelFolder(model: configuration.model, downloadBase: configuration.downloadBase) != nil
    }

    // MARK: Interne

    private func loadedPipeline() async throws -> WhisperKit {
        if let whisper { return whisper }
        if let loadingTask { return try await loadingTask.value }

        let configuration = self.configuration
        let task = Task<WhisperKit, Error> {
            try FileManager.default.createDirectory(at: configuration.downloadBase, withIntermediateDirectories: true)
            let cached = Self.cachedModelFolder(model: configuration.model, downloadBase: configuration.downloadBase)
            let config: WhisperKitConfig
            if let cached {
                // Modèle déjà téléchargé : chargement hors ligne.
                config = WhisperKitConfig(modelFolder: cached.path, verbose: false, prewarm: true, load: true, download: false)
            } else {
                config = WhisperKitConfig(model: configuration.model, downloadBase: configuration.downloadBase, verbose: false, prewarm: true, load: true, download: true)
            }
            return try await WhisperKit(config)
        }
        loadingTask = task
        do {
            let pipeline = try await task.value
            whisper = pipeline
            loadingTask = nil
            if let folder = pipeline.modelFolder {
                Self.rememberModelFolder(folder, model: configuration.model, downloadBase: configuration.downloadBase)
            }
            return pipeline
        } catch {
            loadingTask = nil
            throw SpeechToTextError.modelLoadFailed(error.localizedDescription)
        }
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        guard let delay = configuration.unloadAfter else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    // MARK: Cache des dossiers de modèles

    /// Fichier JSON qui mémorise où chaque modèle a été téléchargé (nom → dossier).
    private static func indexFile(_ downloadBase: URL) -> URL {
        downloadBase.appendingPathComponent("models-index.json")
    }

    static func cachedModelFolder(model: String, downloadBase: URL) -> URL? {
        guard let data = try? Data(contentsOf: indexFile(downloadBase)),
              let index = try? JSONDecoder().decode([String: String].self, from: data),
              let path = index[model]
        else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func rememberModelFolder(_ folder: URL, model: String, downloadBase: URL) {
        var index: [String: String] = [:]
        if let data = try? Data(contentsOf: indexFile(downloadBase)),
           let existing = try? JSONDecoder().decode([String: String].self, from: data) {
            index = existing
        }
        index[model] = folder.path
        if let data = try? JSONEncoder().encode(index) {
            try? data.write(to: indexFile(downloadBase), options: .atomic)
        }
    }
}
#endif
