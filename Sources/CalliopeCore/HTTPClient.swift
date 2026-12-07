import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Abstraction minimale du réseau, pour pouvoir tester Ollama, Tavily et la
/// récupération de pages avec un client factice.
public protocol HTTPClient: Sendable {
    /// Requête classique : renvoie le corps complet et la réponse HTTP.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Requête en streaming : renvoie le corps ligne par ligne (NDJSON, SSE…).
    /// Une réponse HTTP hors 2xx doit produire une erreur `HTTPError.status`.
    func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error>
}

public enum HTTPError: Error, LocalizedError, Equatable {
    case notHTTP
    case status(code: Int, body: String)

    public var errorDescription: String? {
        switch self {
        case .notHTTP:
            return "Réponse réseau inattendue."
        case let .status(code, body):
            let excerpt = body.prefix(300)
            return "Erreur HTTP \(code)\(excerpt.isEmpty ? "" : " : \(excerpt)")"
        }
    }
}

/// Implémentation réelle fondée sur `URLSession`.
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        return (data, http)
    }

    public func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error> {
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    #if canImport(FoundationNetworking)
                    // Linux : pas de `bytes(for:)`, on lit tout puis on découpe (suffisant pour les tests).
                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
                    guard (200..<300).contains(http.statusCode) else {
                        throw HTTPError.status(code: http.statusCode, body: String(decoding: data, as: UTF8.self))
                    }
                    for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                        try Task.checkCancellation()
                        continuation.yield(String(line))
                    }
                    #else
                    // macOS : vrai streaming, chaque ligne est transmise dès qu'elle arrive.
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
                    guard (200..<300).contains(http.statusCode) else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        throw HTTPError.status(code: http.statusCode, body: String(decoding: body, as: UTF8.self))
                    }
                    for try await line in bytes.lines {
                        continuation.yield(line)
                    }
                    #endif
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
