import Foundation

/// Un message d'une conversation avec le modèle.
public struct LLMMessage: Sendable, Equatable, Codable {
    public enum Role: String, Sendable, Codable {
        case system, user, assistant
    }

    public var role: Role
    public var content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }

    public static func system(_ content: String) -> LLMMessage { .init(role: .system, content: content) }
    public static func user(_ content: String) -> LLMMessage { .init(role: .user, content: content) }
}

/// Paramètres de génération, indépendants du fournisseur.
public struct LLMRequest: Sendable, Equatable {
    public var model: String
    public var messages: [LLMMessage]
    public var temperature: Double?
    /// Taille de contexte souhaitée (tokens).
    public var contextLength: Int?
    /// Nombre maximal de tokens générés ; `nil` = pas de limite.
    /// Garde-fou utile : un modèle qui « boucle » (espaces, répétitions) ne s'arrête sinon jamais.
    public var maxOutputTokens: Int?
    /// Réflexion préalable des modèles qui la proposent (gemma4…) : `true`/`false`,
    /// ou `nil` pour le comportement par défaut du modèle. Elle améliore souvent la réponse
    /// mais retarde le premier mot d'une à deux minutes sur un Mac 16 Go.
    public var thinking: Bool?

    public init(model: String, messages: [LLMMessage], temperature: Double? = nil, contextLength: Int? = nil, maxOutputTokens: Int? = nil, thinking: Bool? = nil) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.contextLength = contextLength
        self.maxOutputTokens = maxOutputTokens
        self.thinking = thinking
    }
}

/// Description d'un modèle installé localement.
public struct LLMModelInfo: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Taille sur disque en octets, si connue.
    public var sizeBytes: Int64?

    public init(name: String, sizeBytes: Int64? = nil) {
        self.name = name
        self.sizeBytes = sizeBytes
    }
}

/// Fournisseur de modèle de langage local.
///
/// Première implémentation : `OllamaProvider`. Une implémentation MLX Swift pourra
/// être ajoutée plus tard en se conformant à ce même protocole, sans toucher au reste.
public protocol LLMProvider: Sendable {
    /// Nom lisible (« Ollama », « MLX »…).
    var displayName: String { get }

    /// Génère une réponse en streaming : chaque élément est un fragment de texte à concaténer.
    /// Annuler la tâche qui consomme le flux interrompt la génération.
    func streamCompletion(_ request: LLMRequest) -> AsyncThrowingStream<String, Error>

    /// Modèles disponibles localement.
    func availableModels() async throws -> [LLMModelInfo]
}

/// Événement générique d'une génération, quel que soit le fournisseur.
public enum LLMEvent: Sendable, Equatable {
    /// Réflexion préalable du modèle : à afficher comme « le modèle réfléchit… », jamais à insérer.
    case thinking(String)
    /// Fragment de la réponse.
    case text(String)
    /// Fin de génération ; `stoppedAtTokenLimit` signale une réponse probablement coupée.
    case finished(stoppedAtTokenLimit: Bool)
}

/// Fournisseur capable de distinguer réflexion et réponse (Ollama). Les autres fournisseurs
/// passent par l'implémentation par défaut de `events(for:)`, qui ne produit que du texte.
public protocol LLMEventStreaming: LLMProvider {
    func events(for request: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error>
}

extension LLMProvider {
    /// Flux d'événements : réflexion, texte, fin. Utilisé par le panneau de l'assistant.
    public func eventStream(for request: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error> {
        if let streaming = self as? any LLMEventStreaming {
            return streaming.events(for: request)
        }
        let chunks = streamCompletion(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in chunks { continuation.yield(.text(chunk)) }
                    continuation.yield(.finished(stoppedAtTokenLimit: false))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Commodité : attend la réponse complète.
    public func complete(_ request: LLMRequest) async throws -> String {
        var output = ""
        for try await chunk in streamCompletion(request) {
            output += chunk
        }
        return output
    }
}

public enum LLMError: Error, LocalizedError, Equatable {
    case serverUnreachable(String)
    case modelNotFound(String)
    case provider(String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case let .serverUnreachable(detail):
            return "Le serveur du modèle local ne répond pas. Ollama est-il lancé ? (\(detail))"
        case let .modelNotFound(model):
            return "Le modèle « \(model) » n'est pas installé. Installez-le avec : ollama pull \(model)"
        case let .provider(message):
            return "Erreur du modèle : \(message)"
        case let .invalidResponse(detail):
            return "Réponse inattendue du modèle : \(detail)"
        }
    }
}
