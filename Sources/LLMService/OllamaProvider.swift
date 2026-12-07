import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CalliopeCore

/// Fournisseur LLM fondé sur l'API HTTP locale d'Ollama.
///
/// - `POST /api/chat` avec `"stream": true` : la réponse est du NDJSON, une ligne JSON par
///   fragment (`{"message":{"content":"…"},"done":false}`), la dernière ligne a `"done": true`.
/// - `GET /api/tags` : liste des modèles installés.
public struct OllamaProvider: LLMProvider {
    public let displayName = "Ollama"
    public var baseURL: URL
    /// Durée pendant laquelle Ollama garde le modèle chargé après la requête (ex. "10m", "0" pour décharger).
    public var keepAlive: String?
    private let http: HTTPClient

    public init(baseURL: URL = URL(string: "http://127.0.0.1:11434")!, keepAlive: String? = "10m", http: HTTPClient = URLSessionHTTPClient()) {
        self.baseURL = baseURL
        self.keepAlive = keepAlive
        self.http = http
    }

    // MARK: Requêtes

    struct ChatBody: Encodable {
        struct Options: Encodable {
            var temperature: Double?
            var num_ctx: Int?
        }

        var model: String
        var messages: [LLMMessage]
        var stream: Bool
        var options: Options?
        var keep_alive: String?
    }

    struct ChatChunk: Decodable {
        struct Message: Decodable { var content: String? }
        var message: Message?
        var done: Bool?
        var error: String?
    }

    struct TagsResponse: Decodable {
        struct Model: Decodable { var name: String; var size: Int64? }
        var models: [Model]
    }

    func makeChatRequest(_ request: LLMRequest) throws -> URLRequest {
        var urlRequest = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // La génération peut être longue sur un gros modèle : délai généreux entre deux fragments.
        urlRequest.timeoutInterval = 300
        let options: ChatBody.Options? = (request.temperature == nil && request.contextLength == nil)
            ? nil
            : .init(temperature: request.temperature, num_ctx: request.contextLength)
        let body = ChatBody(model: request.model, messages: request.messages, stream: true, options: options, keep_alive: keepAlive)
        urlRequest.httpBody = try JSONEncoder().encode(body)
        return urlRequest
    }

    /// Décode une ligne NDJSON. Renvoie le fragment de texte (éventuellement vide) et l'indicateur de fin.
    static func parseChunk(_ line: String, model: String) throws -> (text: String, done: Bool) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return ("", false) }
        let chunk: ChatChunk
        do {
            chunk = try JSONDecoder().decode(ChatChunk.self, from: Data(trimmed.utf8))
        } catch {
            throw LLMError.invalidResponse(String(trimmed.prefix(200)))
        }
        if let message = chunk.error {
            if message.localizedCaseInsensitiveContains("not found") {
                throw LLMError.modelNotFound(model)
            }
            throw LLMError.provider(message)
        }
        return (chunk.message?.content ?? "", chunk.done ?? false)
    }

    // MARK: LLMProvider

    public func streamCompletion(_ request: LLMRequest) -> AsyncThrowingStream<String, Error> {
        let http = self.http
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let urlRequest = try makeChatRequest(request)
                    for try await line in http.lines(for: urlRequest) {
                        let (text, done) = try Self.parseChunk(line, model: request.model)
                        if !text.isEmpty { continuation.yield(text) }
                        if done { break }
                    }
                    continuation.finish()
                } catch let HTTPError.status(code, body) {
                    // Ollama renvoie 404 + {"error":"model 'x' not found"} si le modèle n'est pas installé.
                    if code == 404 {
                        continuation.finish(throwing: LLMError.modelNotFound(request.model))
                    } else {
                        continuation.finish(throwing: LLMError.provider("HTTP \(code) \(body.prefix(200))"))
                    }
                } catch let error as URLError {
                    continuation.finish(throwing: LLMError.serverUnreachable(error.localizedDescription))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func availableModels() async throws -> [LLMModelInfo] {
        var urlRequest = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        urlRequest.timeoutInterval = 5
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.data(for: urlRequest)
        } catch let error as URLError {
            throw LLMError.serverUnreachable(error.localizedDescription)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw LLMError.provider("HTTP \(response.statusCode)")
        }
        let tags = try JSONDecoder().decode(TagsResponse.self, from: data)
        return tags.models
            .map { LLMModelInfo(name: $0.name, sizeBytes: $0.size) }
            .sorted { $0.name < $1.name }
    }
}
