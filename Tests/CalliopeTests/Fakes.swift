import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CalliopeCore
import LLMService
import SearchService

/// Client HTTP factice : enregistre les requêtes et renvoie des réponses prédéfinies.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    struct Response {
        var status: Int = 200
        var body: String
        var headers: [String: String] = ["Content-Type": "application/json"]
    }

    private let lock = NSLock()
    private var handler: (URLRequest) throws -> Response
    private(set) var requests: [URLRequest] = []

    init(handler: @escaping (URLRequest) throws -> Response) {
        self.handler = handler
    }

    var recordedRequests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    private func respond(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        lock.lock()
        requests.append(request)
        let handler = self.handler
        lock.unlock()
        let response = try handler(request)
        let http = HTTPURLResponse(url: request.url!, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)!
        return (Data(response.body.utf8), http)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try respond(request)
    }

    func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            do {
                let (data, response) = try respond(request)
                guard (200..<300).contains(response.statusCode) else {
                    throw HTTPError.status(code: response.statusCode, body: String(decoding: data, as: UTF8.self))
                }
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                    continuation.yield(String(line))
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

/// LLM factice : renvoie une réponse découpée en fragments et mémorise les requêtes.
final class FakeLLMProvider: LLMProvider, @unchecked Sendable {
    let displayName = "Factice"
    private let lock = NSLock()
    private var _requests: [LLMRequest] = []
    /// Fonction qui produit la réponse à partir de la requête (ou lève une erreur).
    var respond: @Sendable (LLMRequest) throws -> String

    init(respond: @escaping @Sendable (LLMRequest) throws -> String = { _ in "Réponse." }) {
        self.respond = respond
    }

    var requests: [LLMRequest] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    func streamCompletion(_ request: LLMRequest) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        _requests.append(request)
        lock.unlock()
        let respond = self.respond
        return AsyncThrowingStream { continuation in
            do {
                let text = try respond(request)
                // Découpe en fragments de 7 caractères pour simuler le streaming.
                var index = text.startIndex
                while index < text.endIndex {
                    let end = text.index(index, offsetBy: 7, limitedBy: text.endIndex) ?? text.endIndex
                    continuation.yield(String(text[index..<end]))
                    index = end
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }

    func availableModels() async throws -> [LLMModelInfo] {
        [LLMModelInfo(name: "factice:1b")]
    }
}

/// Moteur de recherche factice : mémorise les requêtes reçues.
final class FakeSearchProvider: SearchProvider, @unchecked Sendable {
    let displayName = "Factice"
    private let lock = NSLock()
    private var _queries: [String] = []
    let results: [SearchResult]

    init(results: [SearchResult]) {
        self.results = results
    }

    var queries: [String] {
        lock.lock(); defer { lock.unlock() }
        return _queries
    }

    func search(query: String, maxResults: Int) async throws -> [SearchResult] {
        let query = try SearchQueryPolicy.validated(query)
        lock.withLock { _queries.append(query) }
        return Array(results.prefix(maxResults))
    }
}

/// Récupération de pages factice.
struct FakePageFetcher: PageFetcher {
    var pages: [URL: String]

    func fetch(_ url: URL) async throws -> ExtractedPage {
        guard let text = pages[url] else { throw PageFetchError.httpStatus(404) }
        return ExtractedPage(title: nil, text: text)
    }
}

/// Bibliothèque construite à partir des templates réels du dépôt (`Templates/`).
func repositoryTemplateLibrary(sourceFile: String = #filePath) -> TemplateLibrary {
    let root = URL(fileURLWithPath: sourceFile)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return TemplateStore(directory: root.appendingPathComponent("Templates")).load()
}
