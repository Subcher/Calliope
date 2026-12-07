import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CalliopeCore

/// Récupère une page web et en extrait le texte.
public protocol PageFetcher: Sendable {
    func fetch(_ url: URL) async throws -> ExtractedPage
}

public enum PageFetchError: Error, LocalizedError, Equatable {
    case unsupportedScheme
    case unsupportedContentType(String)
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedScheme: return "Adresse non prise en charge (seuls http et https sont acceptés)."
        case let .unsupportedContentType(type): return "Type de contenu non pris en charge : \(type)."
        case let .httpStatus(code): return "La page a répondu avec le code HTTP \(code)."
        }
    }
}

/// Implémentation fondée sur `HTTPClient` : GET simple, HTML ou texte brut uniquement.
///
/// Aucune donnée de l'utilisateur n'est envoyée : seulement l'URL renvoyée par le moteur.
public struct HTTPPageFetcher: PageFetcher {
    private let http: HTTPClient
    public var timeout: TimeInterval

    public init(http: HTTPClient = URLSessionHTTPClient(), timeout: TimeInterval = 12) {
        self.http = http
        self.timeout = timeout
    }

    public func fetch(_ url: URL) async throws -> ExtractedPage {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw PageFetchError.unsupportedScheme
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("text/html, text/plain;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
        request.setValue("fr-FR,fr;q=0.9,en;q=0.6", forHTTPHeaderField: "Accept-Language")
        // User-Agent générique, sans information personnelle.
        request.setValue("Mozilla/5.0 (Macintosh) Calliope/0.1", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await http.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw PageFetchError.httpStatus(response.statusCode)
        }
        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "text/html").lowercased()
        let text = Self.decode(data, contentType: contentType)
        if contentType.contains("html") || contentType.contains("xml") {
            return HTMLTextExtractor.extract(html: text)
        } else if contentType.hasPrefix("text/") {
            return ExtractedPage(title: nil, text: HTMLTextExtractor.normalizeLines(text))
        } else {
            throw PageFetchError.unsupportedContentType(contentType)
        }
    }

    /// Décode le corps selon le charset annoncé (UTF-8 par défaut, Latin-1 en secours).
    static func decode(_ data: Data, contentType: String) -> String {
        if contentType.contains("iso-8859-1") || contentType.contains("latin1") || contentType.contains("windows-1252") {
            return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }
}
