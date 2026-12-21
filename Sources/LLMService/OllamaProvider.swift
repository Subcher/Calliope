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
public struct OllamaProvider: LLMEventStreaming {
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
            var num_predict: Int?
        }

        var model: String
        var messages: [LLMMessage]
        var stream: Bool
        var options: Options?
        var keep_alive: String?
        /// Paramètre de premier niveau de `/api/chat` ; absent = défaut du modèle.
        var think: Bool?
    }

    struct ChatChunk: Decodable {
        struct Message: Decodable {
            var content: String?
            /// Raisonnement des modèles « qui réfléchissent », séparé de la réponse par Ollama.
            var thinking: String?
        }
        var message: Message?
        var done: Bool?
        /// Raison de l'arrêt sur la dernière ligne : "stop" (fin normale) ou "length" (limite atteinte).
        var done_reason: String?
        var error: String?
        // Statistiques présentes sur la dernière ligne (durées en nanosecondes).
        var total_duration: Int64?
        var load_duration: Int64?
        var prompt_eval_count: Int?
        var prompt_eval_duration: Int64?
        var eval_count: Int?
        var eval_duration: Int64?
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
        let options: ChatBody.Options? = (request.temperature == nil && request.contextLength == nil && request.maxOutputTokens == nil)
            ? nil
            : .init(temperature: request.temperature, num_ctx: request.contextLength, num_predict: request.maxOutputTokens)
        let body = ChatBody(model: request.model, messages: request.messages, stream: true, options: options, keep_alive: keepAlive, think: request.thinking)
        urlRequest.httpBody = try JSONEncoder().encode(body)
        return urlRequest
    }

    /// Décode une ligne NDJSON. Renvoie le fragment de texte (éventuellement vide) et l'indicateur de fin.
    static func parseChunk(_ line: String, model: String) throws -> (text: String, done: Bool) {
        let parsed = try parseLine(line, model: model)
        return (parsed.text, parsed.stats != nil)
    }

    /// Décode une ligne NDJSON ; `stats` n'est renseigné que sur la dernière ligne (`done: true`).
    static func parseLine(_ line: String, model: String) throws -> (text: String, thinking: String, stats: OllamaGenerationStats?) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return ("", "", nil) }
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
        let text = chunk.message?.content ?? ""
        let thinking = chunk.message?.thinking ?? ""
        guard chunk.done == true else { return (text, thinking, nil) }
        let stats = OllamaGenerationStats(
            stoppedAtTokenLimit: chunk.done_reason == "length",
            totalDuration: chunk.total_duration.map(Self.seconds),
            loadDuration: chunk.load_duration.map(Self.seconds),
            promptTokens: chunk.prompt_eval_count,
            promptDuration: chunk.prompt_eval_duration.map(Self.seconds),
            outputTokens: chunk.eval_count,
            outputDuration: chunk.eval_duration.map(Self.seconds)
        )
        return (text, thinking, stats)
    }

    private static func seconds(_ nanoseconds: Int64) -> Double { Double(nanoseconds) / 1_000_000_000 }

    // MARK: LLMProvider

    public func streamCompletion(_ request: LLMRequest) -> AsyncThrowingStream<String, Error> {
        let events = streamEvents(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        if case let .text(text) = event { continuation.yield(text) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Comme `streamCompletion`, avec en plus les statistiques de fin de génération
    /// (vitesse en tokens/s, temps de chargement…), utilisées par le benchmark.
    public func streamEvents(_ request: LLMRequest) -> AsyncThrowingStream<OllamaStreamEvent, Error> {
        let http = self.http
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let urlRequest = try makeChatRequest(request)
                    for try await line in http.lines(for: urlRequest) {
                        let (text, thinking, stats) = try Self.parseLine(line, model: request.model)
                        if !thinking.isEmpty { continuation.yield(.thinking(thinking)) }
                        if !text.isEmpty { continuation.yield(.text(text)) }
                        if let stats {
                            continuation.yield(.finished(stats))
                            break
                        }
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

    public func events(for request: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error> {
        let source = streamEvents(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in source {
                        switch event {
                        case let .thinking(text): continuation.yield(.thinking(text))
                        case let .text(text): continuation.yield(.text(text))
                        case let .finished(stats): continuation.yield(.finished(stoppedAtTokenLimit: stats.stoppedAtTokenLimit))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Modèles actuellement chargés en mémoire (`GET /api/ps`), avec leur occupation mémoire.
    public func loadedModels() async throws -> [OllamaLoadedModel] {
        var urlRequest = URLRequest(url: baseURL.appendingPathComponent("api/ps"))
        urlRequest.timeoutInterval = 5
        let (data, response) = try await http.data(for: urlRequest)
        guard (200..<300).contains(response.statusCode) else {
            throw LLMError.provider("HTTP \(response.statusCode)")
        }
        struct PSResponse: Decodable {
            struct Model: Decodable { var name: String; var size: Int64?; var size_vram: Int64? }
            var models: [Model]
        }
        return try JSONDecoder().decode(PSResponse.self, from: data).models.map {
            OllamaLoadedModel(name: $0.name, sizeBytes: $0.size ?? 0, gpuBytes: $0.size_vram ?? 0)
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

/// Événement du flux Ollama : fragments de réflexion éventuels, fragments de texte, puis statistiques finales.
public enum OllamaStreamEvent: Sendable, Equatable {
    /// Raisonnement du modèle (modèles « qui réfléchissent ») : ne fait pas partie de la réponse.
    case thinking(String)
    case text(String)
    case finished(OllamaGenerationStats)
}

/// Statistiques renvoyées par Ollama en fin de génération (durées en secondes).
public struct OllamaGenerationStats: Sendable, Equatable {
    /// La génération a été coupée par la limite `maxOutputTokens` (réponse probablement incomplète).
    public var stoppedAtTokenLimit: Bool = false
    public var totalDuration: Double?
    public var loadDuration: Double?
    public var promptTokens: Int?
    public var promptDuration: Double?
    public var outputTokens: Int?
    public var outputDuration: Double?

    /// Vitesse de génération en tokens par seconde.
    public var outputTokensPerSecond: Double? {
        guard let outputTokens, let outputDuration, outputDuration > 0 else { return nil }
        return Double(outputTokens) / outputDuration
    }

    /// Vitesse de lecture du prompt en tokens par seconde.
    public var promptTokensPerSecond: Double? {
        guard let promptTokens, let promptDuration, promptDuration > 0 else { return nil }
        return Double(promptTokens) / promptDuration
    }
}

/// Modèle chargé en mémoire par Ollama.
public struct OllamaLoadedModel: Sendable, Equatable {
    public var name: String
    public var sizeBytes: Int64
    /// Partie chargée sur le GPU (sur Apple Silicon, mémoire unifiée).
    public var gpuBytes: Int64
}
