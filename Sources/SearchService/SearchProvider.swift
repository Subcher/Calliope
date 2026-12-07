import Foundation

/// Un résultat brut renvoyé par le moteur de recherche.
public struct SearchResult: Sendable, Equatable, Identifiable {
    public var id: URL { url }
    public var title: String
    public var url: URL
    /// Extrait fourni par le moteur (utilisé si la page elle-même ne peut pas être récupérée).
    public var snippet: String

    public init(title: String, url: URL, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

/// Moteur de recherche web.
///
/// **Confidentialité** : un fournisseur ne reçoit que la requête (quelques mots), jamais le
/// contenu des séances. La requête est contrôlée par `SearchQueryPolicy` avant l'envoi.
public protocol SearchProvider: Sendable {
    var displayName: String { get }
    func search(query: String, maxResults: Int) async throws -> [SearchResult]
}

public enum SearchError: Error, LocalizedError, Equatable {
    case missingAPIKey
    case emptyQuery
    case queryTooLong(limit: Int)
    case invalidAPIKey
    case rateLimited
    case provider(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Aucune clé d'API de recherche n'est enregistrée. Ajoutez votre clé Tavily dans les réglages."
        case .emptyQuery:
            return "La requête de recherche est vide."
        case let .queryTooLong(limit):
            return "La requête dépasse \(limit) caractères. Pour protéger le contenu de vos séances, seule une requête courte peut être envoyée au moteur de recherche."
        case .invalidAPIKey:
            return "La clé d'API de recherche est refusée. Vérifiez-la dans les réglages."
        case .rateLimited:
            return "Le quota de recherche est atteint. Réessayez plus tard."
        case let .provider(message):
            return "Erreur du moteur de recherche : \(message)"
        }
    }
}

/// Règles appliquées à toute requête avant qu'elle ne quitte la machine.
public enum SearchQueryPolicy {
    /// Longueur maximale d'une requête : assez pour une question précise,
    /// trop court pour envoyer par erreur une séance entière.
    public static let maxLength = 300

    /// Nettoie la requête (espaces, sauts de ligne) et vérifie sa longueur.
    public static func validated(_ query: String) throws -> String {
        let collapsed = query
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { throw SearchError.emptyQuery }
        guard collapsed.count <= maxLength else { throw SearchError.queryTooLong(limit: maxLength) }
        return collapsed
    }
}
