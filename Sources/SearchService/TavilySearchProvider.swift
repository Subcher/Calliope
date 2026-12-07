import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CalliopeCore

/// Recherche web via l'API Tavily (`POST https://api.tavily.com/search`).
///
/// La clé est lue dans le `SecretStore` (le Trousseau) à chaque recherche : elle n'est
/// jamais écrite dans les réglages ni dans les journaux.
public struct TavilySearchProvider: SearchProvider {
    public let displayName = "Tavily"
    public static let endpoint = URL(string: "https://api.tavily.com/search")!

    private let secrets: SecretStore
    private let http: HTTPClient

    public init(secrets: SecretStore, http: HTTPClient = URLSessionHTTPClient()) {
        self.secrets = secrets
        self.http = http
    }

    struct RequestBody: Encodable {
        var query: String
        var max_results: Int
        var search_depth = "basic"
        var include_answer = false
        var include_raw_content = false
        var include_images = false
    }

    struct ResponseBody: Decodable {
        struct Result: Decodable {
            var title: String?
            var url: String
            var content: String?
        }
        var results: [Result]
    }

    func makeRequest(query: String, maxResults: Int, apiKey: String) throws -> URLRequest {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // Seule la requête (déjà validée) est envoyée : aucun contenu de séance.
        request.httpBody = try JSONEncoder().encode(RequestBody(query: query, max_results: max(1, min(maxResults, 20))))
        return request
    }

    public func search(query: String, maxResults: Int) async throws -> [SearchResult] {
        let query = try SearchQueryPolicy.validated(query)
        guard let apiKey = try secrets.secret(for: SecretKeys.tavilyAPIKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty
        else { throw SearchError.missingAPIKey }

        let (data, response) = try await http.data(for: makeRequest(query: query, maxResults: maxResults, apiKey: apiKey))
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw SearchError.invalidAPIKey
        case 429, 432, 433: throw SearchError.rateLimited
        default: throw SearchError.provider("HTTP \(response.statusCode) \(String(decoding: data.prefix(200), as: UTF8.self))")
        }

        let body = try JSONDecoder().decode(ResponseBody.self, from: data)
        var seen = Set<URL>()
        return body.results.compactMap { result in
            guard let url = URL(string: result.url),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  seen.insert(url).inserted
            else { return nil }
            let title = result.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SearchResult(
                title: (title?.isEmpty == false ? title! : url.host ?? url.absoluteString),
                url: url,
                snippet: result.content ?? ""
            )
        }
    }
}
