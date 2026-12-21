import Foundation

/// Informations matérielles utiles pour choisir les modèles par défaut.
public struct SystemInfo: Sendable, Equatable {
    /// Mémoire physique totale, en octets (équivalent de `sysctl hw.memsize` sur macOS).
    public var physicalMemoryBytes: UInt64

    public init(physicalMemoryBytes: UInt64) {
        self.physicalMemoryBytes = physicalMemoryBytes
    }

    /// Lit la configuration de la machine courante.
    public static var current: SystemInfo {
        // `ProcessInfo.physicalMemory` renvoie la même valeur que `hw.memsize` sur macOS.
        SystemInfo(physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
    }

    /// RAM en Go (base 1024), arrondie à l'entier le plus proche.
    public var memoryGB: Int {
        Int((Double(physicalMemoryBytes) / 1_073_741_824).rounded())
    }

    /// Catégorie de mémoire, utilisée pour les recommandations.
    public var memoryTier: MemoryTier {
        MemoryTier(memoryGB: memoryGB)
    }
}

/// Paliers de RAM pour lesquels on propose des modèles différents.
public enum MemoryTier: String, Sendable, CaseIterable {
    /// Moins de 14 Go (8 Go typiquement).
    case small
    /// 14 à 22 Go (16 Go typiquement).
    case medium
    /// 22 à 44 Go (24, 32, 36 Go…).
    case large
    /// 44 Go et plus.
    case xlarge

    public init(memoryGB: Int) {
        switch memoryGB {
        case ..<14: self = .small
        case 14..<22: self = .medium
        case 22..<44: self = .large
        default: self = .xlarge
        }
    }
}

/// Recommandations de modèles par défaut selon la RAM.
///
/// Ce sont des valeurs de départ prudentes : elles doivent être confirmées par
/// le benchmark du jalon J0 sur la machine réelle, et restent modifiables dans les réglages.
public struct ModelRecommendation: Sendable, Equatable {
    /// Modèle Ollama recommandé.
    public var llmModel: String
    /// Autres modèles Ollama à comparer lors du benchmark.
    public var llmAlternatives: [String]
    /// Modèle WhisperKit recommandé (nom de dossier dans le dépôt argmaxinc/whisperkit-coreml).
    public var whisperModel: String
    /// Faut-il décharger Whisper après une période d'inactivité ?
    public var unloadWhisperWhenIdle: Bool

    public static func forTier(_ tier: MemoryTier) -> ModelRecommendation {
        // large-v3-turbo compressé (≈ 632 Mo) : multilingue, bon en français, rapide sur Apple Silicon.
        let whisper = "openai_whisper-large-v3-v20240930_turbo_632MB"
        switch tier {
        case .small:
            return ModelRecommendation(
                llmModel: "gemma4:e4b",
                llmAlternatives: ["gemma4:e2b"],
                whisperModel: whisper,
                unloadWhisperWhenIdle: true
            )
        case .medium:
            return ModelRecommendation(
                llmModel: "gemma4:12b",
                // Validé par le benchmark J0 sur MacBook Air M3 16 Go : gemma4:12b nettement préféré
                // pour la qualité ; mistral-nemo:12b répond plus vite (pas de réflexion préalable).
                // gemma4:e4b écarté : 9,6 Go à télécharger, plus que le 12b.
                llmAlternatives: ["mistral-nemo:12b"],
                whisperModel: whisper,
                // Mesuré au J0 : recharger Whisper prend environ 13 s, pour seulement 0,6 Go de
                // mémoire. On le garde donc chargé, sinon chaque dictée commencerait par une attente.
                unloadWhisperWhenIdle: false
            )
        case .large:
            return ModelRecommendation(
                llmModel: "mistral-small3.2:24b",
                llmAlternatives: ["gemma4:26b", "gemma4:12b"],
                whisperModel: whisper,
                unloadWhisperWhenIdle: false
            )
        case .xlarge:
            return ModelRecommendation(
                llmModel: "mistral-small3.2:24b",
                llmAlternatives: ["gemma4:31b", "gemma4:26b"],
                whisperModel: "openai_whisper-large-v3-v20240930_turbo",
                unloadWhisperWhenIdle: false
            )
        }
    }
}
