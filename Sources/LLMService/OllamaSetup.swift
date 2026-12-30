import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CalliopeCore

/// Avancement du téléchargement d'un modèle par Ollama.
public struct OllamaPullProgress: Sendable, Equatable {
    public var completed: Int64
    public var total: Int64
    /// Tout est téléchargé, Ollama vérifie les fichiers.
    public var isVerifying: Bool

    public init(completed: Int64, total: Int64, isVerifying: Bool) {
        self.completed = completed
        self.total = total
        self.isVerifying = isVerifying
    }

    public var fraction: Double { total > 0 ? min(1, Double(completed) / Double(total)) : 0 }
}

/// Un modèle est fait de plusieurs fichiers, annoncés l'un après l'autre : on additionne.
struct PullAccumulator {
    private var layers: [String: (completed: Int64, total: Int64)] = [:]
    private(set) var isFinished = false

    private struct Line: Decodable {
        var status: String?
        var digest: String?
        var total: Int64?
        var completed: Int64?
        var error: String?
    }

    mutating func add(_ line: String, model: String) throws -> OllamaPullProgress? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        guard let parsed = try? JSONDecoder().decode(Line.self, from: Data(trimmed.utf8)) else {
            throw LLMError.invalidResponse(String(trimmed.prefix(200)))
        }
        if let message = parsed.error { throw LLMError.provider(message) }
        if let digest = parsed.digest, let total = parsed.total {
            layers[digest] = (parsed.completed ?? layers[digest]?.completed ?? 0, total)
        }
        if parsed.status == "success" { isFinished = true }
        let completed = layers.values.reduce(0) { $0 + $1.completed }, total = layers.values.reduce(0) { $0 + $1.total }
        let isVerifying = isFinished || (parsed.digest == nil && total > 0 && completed >= total)
        return OllamaPullProgress(completed: completed, total: total, isVerifying: isVerifying)
    }
}

extension OllamaProvider {
    /// Télécharge un modèle (`POST /api/pull`). Annuler la tâche met en pause : Ollama reprend où il en était.
    public func pull(_ model: String, http: HTTPClient = URLSessionHTTPClient()) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/pull"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // La vérification d'un gros fichier peut durer sans rien envoyer.
        request.timeoutInterval = 600
        request.httpBody = try? JSONEncoder().encode(["model": model])
        let prepared = request
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var progress = PullAccumulator()
                    for try await line in http.lines(for: prepared) {
                        if let update = try progress.add(line, model: model) { continuation.yield(update) }
                        if progress.isFinished { break }
                    }
                    guard progress.isFinished else { throw LLMError.provider("le téléchargement s'est interrompu") }
                    continuation.finish()
                } catch let error as URLError where error.code != .cancelled {
                    continuation.finish(throwing: LLMError.serverUnreachable(error.localizedDescription))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Taille d'un modèle avant de le télécharger.
public enum OllamaModelSize {
    /// Valeurs approximatives, si le catalogue d'Ollama ne répond pas.
    static let known: [String: Int64] = [
        "gemma4:12b": 7_600_000_000, "gemma4:e4b": 9_600_000_000, "mistral-small3.2:24b": 15_000_000_000,
    ]

    static func manifestURL(for model: String) -> URL? {
        let parts = model.split(separator: ":", maxSplits: 1).map(String.init)
        guard let name = parts.first, !name.isEmpty else { return nil }
        let path = name.contains("/") ? name : "library/\(name)"
        return URL(string: "https://registry.ollama.ai/v2/\(path)/manifests/\(parts.count > 1 ? parts[1] : "latest")")
    }

    static func parse(_ data: Data) -> Int64? {
        struct Manifest: Decodable {
            struct Layer: Decodable { var size: Int64 }
            var layers: [Layer]
        }
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return nil }
        let size = manifest.layers.reduce(0) { $0 + $1.size }
        return size > 0 ? size : nil
    }

    public static func fetch(_ model: String, http: HTTPClient = URLSessionHTTPClient()) async -> Int64? {
        guard let url = manifestURL(for: model) else { return known[model] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await http.data(for: request), response.statusCode == 200 else { return known[model] }
        return parse(data) ?? known[model]
    }
}
