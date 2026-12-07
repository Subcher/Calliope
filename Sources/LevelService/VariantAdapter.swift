import Foundation
import CalliopeCore
import LLMService

/// Un groupe de niveau, tel que décrit par l'enseignant : un nom et un texte libre.
public struct LevelGroupDescription: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var description: String

    public init(id: UUID = UUID(), name: String, description: String) {
        self.id = id
        self.name = name
        self.description = description
    }
}

/// Variante produite par le LLM, avec les empreintes nécessaires au suivi des modifications.
public struct GeneratedVariant: Sendable, Equatable {
    public var groupID: UUID
    public var content: String
    public var masterFingerprint: ContentFingerprint
    public var generatedFingerprint: ContentFingerprint
}

/// Événements de génération, pour afficher la variante au fil de l'eau.
public enum AdaptationEvent: Sendable, Equatable {
    case started(groupID: UUID)
    case delta(groupID: UUID, text: String)
    case finished(GeneratedVariant)
    case failed(groupID: UUID, message: String)
}

/// Génère des variantes d'une séance maître pour des groupes de niveau.
public struct VariantAdapter: Sendable {
    public var llm: LLMProvider
    public var library: TemplateLibrary
    public var model: String
    public var contextLength: Int?

    public init(llm: LLMProvider, library: TemplateLibrary, model: String, contextLength: Int? = 8192) {
        self.llm = llm
        self.library = library
        self.model = model
        self.contextLength = contextLength
    }

    /// Adapte la séance pour un groupe (streaming).
    public func adapt(master: String, to group: LevelGroupDescription) -> AsyncThrowingStream<AdaptationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(master: master, group: group, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// « Adapter à tous les groupes » : les groupes sont traités **l'un après l'autre**
    /// (un LLM local ne gagne rien à générer en parallèle et consommerait plus de mémoire).
    /// L'échec d'un groupe n'interrompt pas les suivants.
    public func adaptAll(master: String, groups: [LevelGroupDescription]) -> AsyncThrowingStream<AdaptationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for group in groups {
                    if Task.isCancelled { break }
                    do {
                        try await run(master: master, group: group, continuation: continuation)
                    } catch is CancellationError {
                        break
                    } catch {
                        let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                        continuation.yield(.failed(groupID: group.id, message: message))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(master: String, group: LevelGroupDescription, continuation: AsyncThrowingStream<AdaptationEvent, Error>.Continuation) async throws {
        let prompt = try PromptBuilder(library: library).buildAdaptation(
            master: master,
            groupName: group.name,
            groupDescription: group.description
        )
        continuation.yield(.started(groupID: group.id))
        var output = ""
        for try await chunk in llm.streamCompletion(prompt.request(model: model, contextLength: contextLength)) {
            try Task.checkCancellation()
            output += chunk
            continuation.yield(.delta(groupID: group.id, text: chunk))
        }
        let content = output.trimmingCharacters(in: .whitespacesAndNewlines)
        continuation.yield(.finished(GeneratedVariant(
            groupID: group.id,
            content: content,
            masterFingerprint: ContentFingerprint(master),
            generatedFingerprint: ContentFingerprint(content)
        )))
    }
}
