import Foundation

/// Réglages de l'application, sérialisés en JSON dans
/// `~/Library/Application Support/Calliope/settings.json`.
///
/// Les clés d'API ne sont **jamais** stockées ici : elles vont dans le Trousseau (Keychain).
/// Les champs optionnels « nil » signifient « utiliser la recommandation automatique ».
public struct AppSettings: Codable, Sendable, Equatable {
    // MARK: LLM
    /// Adresse du serveur Ollama local.
    public var ollamaBaseURL: URL
    /// Modèle Ollama choisi ; `nil` = recommandation selon la RAM.
    public var llmModel: String?
    /// Taille de contexte demandée à Ollama (`num_ctx`). Une séance + une variante tiennent dans 8k.
    public var llmContextLength: Int
    /// Combien de temps Ollama garde le modèle en mémoire après une requête (format Ollama, ex. "10m").
    public var llmKeepAlive: String
    /// Nombre maximal de tokens générés par réponse (`num_predict`) : garde-fou contre les boucles.
    /// Une séance complète fait environ 1 000 à 2 000 tokens, plus 1 000 à 2 500 tokens de réflexion
    /// pour gemma4 (mesuré au benchmark J0).
    public var llmMaxOutputTokens: Int
    /// Réflexion préalable du modèle : `nil` = défaut du modèle, `false` = réponses plus rapides.
    /// Décision J0 : `nil` par défaut. gemma4 réfléchit alors de lui-même, ce qui donne une meilleure
    /// qualité. On n'envoie pas `true` explicitement : Ollama refuserait la requête pour un modèle
    /// sans réflexion, comme mistral-nemo.
    public var llmThinking: Bool?
    /// Réfléchir aussi avant d'adapter une séance à un groupe. Non par défaut : l'adaptation réécrit
    /// un texte existant en suivant une consigne, et la réflexion pouvait dépasser 8 minutes.
    public var adaptationThinking: Bool

    // MARK: Dictée
    /// Modèle WhisperKit choisi ; `nil` = recommandation selon la RAM.
    public var whisperModel: String?
    /// Langue imposée à Whisper (code ISO 639-1).
    public var whisperLanguage: String
    /// Vocabulaire passé à Whisper comme « prompt initial » (un terme par ligne ou séparés par des virgules).
    public var whisperVocabulary: String
    /// Décharger Whisper après ce délai d'inactivité (secondes) ; `nil` = recommandation selon la RAM.
    public var whisperUnloadAfterSeconds: Int?
    /// Dictée partout dans macOS : un appui sur fn / 🌐 pour lancer, un autre pour arrêter.
    public var dictationHotkeyEnabled: Bool

    // MARK: Bulletins
    /// Bulle déplaçable, visible quand une autre app est active.
    public var bubbleEnabled: Bool
    /// Bouton « Reformuler » au-dessus du texte sélectionné dans Safari.
    public var selectionButtonEnabled: Bool

    // MARK: Recherche
    /// Nombre de résultats de recherche à récupérer et résumer.
    public var searchMaxResults: Int
    /// Nombre maximal de caractères conservés par page web avant résumé.
    public var searchMaxCharactersPerPage: Int

    // MARK: Mises à jour
    /// Chercher une nouvelle version au lancement, puis chaque jour.
    public var checksForUpdates: Bool

    // MARK: Fichiers
    /// Dossier des templates de prompts ; `nil` = dossier par défaut dans Application Support.
    public var templatesDirectory: URL?

    public init(
        ollamaBaseURL: URL = URL(string: "http://127.0.0.1:11434")!,
        llmModel: String? = nil,
        llmContextLength: Int = 8192,
        llmKeepAlive: String = "10m",
        llmMaxOutputTokens: Int = 6144,
        llmThinking: Bool? = nil,
        adaptationThinking: Bool = false,
        whisperModel: String? = nil,
        whisperLanguage: String = "fr",
        whisperVocabulary: String = AppSettings.defaultWhisperVocabulary,
        whisperUnloadAfterSeconds: Int? = nil,
        dictationHotkeyEnabled: Bool = true,
        bubbleEnabled: Bool = true,
        selectionButtonEnabled: Bool = true,
        searchMaxResults: Int = 5,
        searchMaxCharactersPerPage: Int = 6000,
        checksForUpdates: Bool = true,
        templatesDirectory: URL? = nil
    ) {
        self.ollamaBaseURL = ollamaBaseURL
        self.llmModel = llmModel
        self.llmContextLength = llmContextLength
        self.llmKeepAlive = llmKeepAlive
        self.llmMaxOutputTokens = llmMaxOutputTokens
        self.llmThinking = llmThinking
        self.adaptationThinking = adaptationThinking
        self.whisperModel = whisperModel
        self.whisperLanguage = whisperLanguage
        self.whisperVocabulary = whisperVocabulary
        self.whisperUnloadAfterSeconds = whisperUnloadAfterSeconds
        self.dictationHotkeyEnabled = dictationHotkeyEnabled
        self.bubbleEnabled = bubbleEnabled
        self.selectionButtonEnabled = selectionButtonEnabled
        self.searchMaxResults = searchMaxResults
        self.searchMaxCharactersPerPage = searchMaxCharactersPerPage
        self.checksForUpdates = checksForUpdates
        self.templatesDirectory = templatesDirectory
    }

    /// Décodage tolérant : une clé absente (ancien fichier de réglages) prend sa valeur par défaut.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ollamaBaseURL = try c.decodeIfPresent(URL.self, forKey: .ollamaBaseURL) ?? d.ollamaBaseURL
        llmModel = try c.decodeIfPresent(String.self, forKey: .llmModel)
        llmContextLength = try c.decodeIfPresent(Int.self, forKey: .llmContextLength) ?? d.llmContextLength
        llmKeepAlive = try c.decodeIfPresent(String.self, forKey: .llmKeepAlive) ?? d.llmKeepAlive
        llmMaxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .llmMaxOutputTokens) ?? d.llmMaxOutputTokens
        llmThinking = try c.decodeIfPresent(Bool.self, forKey: .llmThinking)
        adaptationThinking = try c.decodeIfPresent(Bool.self, forKey: .adaptationThinking) ?? d.adaptationThinking
        whisperModel = try c.decodeIfPresent(String.self, forKey: .whisperModel)
        whisperLanguage = try c.decodeIfPresent(String.self, forKey: .whisperLanguage) ?? d.whisperLanguage
        whisperVocabulary = try c.decodeIfPresent(String.self, forKey: .whisperVocabulary) ?? d.whisperVocabulary
        whisperUnloadAfterSeconds = try c.decodeIfPresent(Int.self, forKey: .whisperUnloadAfterSeconds)
        dictationHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .dictationHotkeyEnabled) ?? d.dictationHotkeyEnabled
        bubbleEnabled = try c.decodeIfPresent(Bool.self, forKey: .bubbleEnabled) ?? d.bubbleEnabled
        selectionButtonEnabled = try c.decodeIfPresent(Bool.self, forKey: .selectionButtonEnabled) ?? d.selectionButtonEnabled
        searchMaxResults = try c.decodeIfPresent(Int.self, forKey: .searchMaxResults) ?? d.searchMaxResults
        searchMaxCharactersPerPage = try c.decodeIfPresent(Int.self, forKey: .searchMaxCharactersPerPage) ?? d.searchMaxCharactersPerPage
        checksForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checksForUpdates) ?? d.checksForUpdates
        templatesDirectory = try c.decodeIfPresent(URL.self, forKey: .templatesDirectory)
    }

    // MARK: Valeurs effectives (réglage explicite, sinon recommandation)

    public func effectiveLLMModel(for system: SystemInfo) -> String {
        llmModel ?? ModelRecommendation.forTier(system.memoryTier).llmModel
    }

    public func effectiveWhisperModel(for system: SystemInfo) -> String {
        whisperModel ?? ModelRecommendation.forTier(system.memoryTier).whisperModel
    }

    /// Délai avant déchargement de Whisper ; `nil` = ne jamais décharger.
    public func effectiveWhisperUnloadDelay(for system: SystemInfo) -> Int? {
        if let explicit = whisperUnloadAfterSeconds {
            return explicit > 0 ? explicit : nil
        }
        return ModelRecommendation.forTier(system.memoryTier).unloadWhisperWhenIdle ? 120 : nil
    }

    /// Vocabulaire par défaut. Seuls les termes rares ou les noms propres sont utiles : Whisper
    /// connaît déjà « aquarelle » ou « composition ». Le prompt est limité à environ 600 caractères
    /// (`WhisperPrompt.defaultMaxCharacters`) ; au-delà, les derniers termes sont ignorés.
    /// Complété après le benchmark J0 : « encre » était transcrit « oncle ».
    public static let defaultWhisperVocabulary = """
    lavis, grisaille, camaïeu, sanguine, fusain, pastel gras, encre, encre de Chine, brou de noix, \
    aplat, nuancier, cercle chromatique, couleurs complémentaires, point de fuite, hors-champ, \
    monotype, linogravure, pochoir, frottage, tirage, tirage fantôme, rouleau encreur, plaque, \
    ready-made, land art, Turner, Constable, Kandinsky, Matisse, Miró, Klee, Mondrian, Soulages, \
    Niki de Saint Phalle, Louise Bourgeois, Arcimboldo, Hokusai, Goldsworthy, Giacometti, Calder, \
    Dubuffet, Basquiat, Duchamp
    """
}
