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
                    // Linux (tests uniquement) : pas de `bytes(for:)`, on passe par un délégué
                    // qui transmet les lignes au fil de l'eau, comme sur macOS.
                    let lines = LinuxLineStreamer.stream(request)
                    for try await line in lines {
                        try Task.checkCancellation()
                        continuation.yield(line)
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

#if canImport(FoundationNetworking)
/// Lecture ligne à ligne d'une réponse HTTP sous Linux, où `URLSession.bytes(for:)` n'existe pas.
/// Sert seulement à exécuter les tests et le benchmark dans un conteneur Linux.
final class LinuxLineStreamer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private var buffer = Data()
    private var statusCode = 200

    private init(continuation: AsyncThrowingStream<String, Error>.Continuation) {
        self.continuation = continuation
    }

    static func stream(_ request: URLRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let delegate = LinuxLineStreamer(continuation: continuation)
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        guard (200..<300).contains(statusCode) else { return }
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            continuation.yield(String(decoding: line, as: UTF8.self))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let error {
            continuation.finish(throwing: error)
        } else if !(200..<300).contains(statusCode) {
            continuation.finish(throwing: HTTPError.status(code: statusCode, body: String(decoding: buffer, as: UTF8.self)))
        } else {
            if !buffer.isEmpty { continuation.yield(String(decoding: buffer, as: UTF8.self)) }
            continuation.finish()
        }
    }
}
#endif
