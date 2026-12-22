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

    /// Groupes proposés au premier lancement ; l'enseignant les modifie ou les supprime.
    public static let defaults: [LevelGroupDescription] = [
        LevelGroupDescription(name: "Dyslexiques", description: """
        La difficulté est la lecture, pas la compréhension : garde la même exigence artistique.
        - Phrases courtes, une seule idée par phrase, une seule action par ligne.
        - Consigne découpée en étapes numérotées.
        - Mots simples et fréquents ; garde les termes d'arts plastiques, avec une explication entre parenthèses.
        - Mots importants en gras, jamais d'italique, pas de longs paragraphes.
        - Prévois que la consigne soit lue à voix haute et que l'élève puisse répondre à l'oral ou par un croquis.
        """),
        LevelGroupDescription(name: "Segpa", description: """
        Élèves en grande difficulté scolaire, à l'aise dans la pratique, vite découragés par l'écrit.
        - Consigne très courte et concrète, dite en une ou deux phrases.
        - Moins d'étapes, une seule tâche à la fois, avec une démonstration avant chaque geste technique.
        - Moins de temps d'écrit et d'explication, plus de temps de pratique.
        - Vocabulaire courant ; deux ou trois mots nouveaux au maximum, expliqués.
        - Verbalisation guidée par des questions simples.
        - Deux ou trois critères de réussite, formulés « Je sais… » ou « J'ai… ».
        """),
    ]
}

/// Variante produite par le LLM, avec les empreintes nécessaires au suivi des modifications.
public struct GeneratedVariant: Sendable, Equatable {
    public var groupID: UUID
    public var content: String
    public var masterFingerprint: ContentFingerprint
    public var generatedFingerprint: ContentFingerprint
    /// Réponse coupée par la limite de longueur.
    public var truncated = false
}

/// Événements de génération, pour afficher la variante au fil de l'eau.
public enum AdaptationEvent: Sendable, Equatable {
    case started(groupID: UUID)
    /// Le modèle réfléchit avant d'écrire.
    case thinking(groupID: UUID)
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
    public var maxOutputTokens: Int?
    public var thinking: Bool?
    /// Séquence de la séance à adapter.
    public var context: SeanceContext?

    public init(
        llm: LLMProvider, library: TemplateLibrary, model: String, contextLength: Int? = 8192,
        maxOutputTokens: Int? = nil, thinking: Bool? = nil, context: SeanceContext? = nil
    ) {
        self.maxOutputTokens = maxOutputTokens
        self.thinking = thinking
        self.context = context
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
        let prompt = try PromptBuilder(library: library, context: context).buildAdaptation(
            master: master,
            groupName: group.name,
            groupDescription: group.description
        )
        continuation.yield(.started(groupID: group.id))
        var output = ""
        var truncated = false
        let request = prompt.request(model: model, contextLength: contextLength, maxOutputTokens: maxOutputTokens, thinking: thinking)
        for try await event in llm.guardedEventStream(for: request) {
            try Task.checkCancellation()
            switch event {
            case .thinking:
                continuation.yield(.thinking(groupID: group.id))
            case let .text(chunk):
                output += chunk
                continuation.yield(.delta(groupID: group.id, text: chunk))
            case let .finished(stoppedAtTokenLimit):
                truncated = stoppedAtTokenLimit
            }
        }
        // Un flux interrompu se termine parfois sans erreur : ne pas enregistrer un texte incomplet.
        try Task.checkCancellation()
        let content = Self.clean(output)
        guard !content.isEmpty else { throw LLMError.invalidResponse("le modèle n'a rien écrit. Réessayez, ou choisissez un autre modèle dans Réglages › Modèle") }
        continuation.yield(.finished(GeneratedVariant(
            groupID: group.id,
            content: content,
            masterFingerprint: ContentFingerprint(master),
            generatedFingerprint: ContentFingerprint(content),
            truncated: truncated
        )))
    }

    /// Retire le bloc de code dont certains modèles entourent toute leur réponse.
    static func clean(_ output: String) -> String {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = text.components(separatedBy: "\n")
        guard lines.count > 2, ["```", "```markdown", "```md"].contains(lines[0].lowercased()), lines.last == "```" else { return text }
        lines.removeFirst()
        lines.removeLast()
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
