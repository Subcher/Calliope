import Foundation
import Testing
import CalliopeCore
import LLMService
@testable import LevelService

@Suite("Groupes de niveau et variantes")
struct LevelTests {
    let master = "# Monotype\n\nConsigne : encrer une plaque et dessiner au doigt."

    // MARK: Suivi des modifications

    @Test func statusLifecycle() {
        #expect(VariantSync.status(of: nil, master: master) == .missing)

        let generatedText = "# Monotype (adapté)\n\nConsigne courte."
        var variant = VariantSnapshot(
            content: generatedText,
            masterFingerprintAtGeneration: ContentFingerprint(master),
            generatedFingerprint: ContentFingerprint(generatedText)
        )
        #expect(VariantSync.status(of: variant, master: master) == .upToDate)
        // Espaces en fin de texte : pas une vraie modification.
        #expect(VariantSync.status(of: variant, master: master + "\n\n") == .upToDate)

        let editedMaster = master + "\nMatériel : encre."
        #expect(VariantSync.status(of: variant, master: editedMaster) == .masterChanged)

        variant.content += "\nAjout de l'enseignant."
        #expect(VariantSync.status(of: variant, master: master) == .editedByHand)
        #expect(VariantSync.status(of: variant, master: editedMaster) == .masterChangedAndEditedByHand)
    }

    @Test func handWrittenVariantIsNeverOverwrittenSilently() {
        let handWritten = VariantSnapshot(content: "Écrite à la main", masterFingerprintAtGeneration: nil, generatedFingerprint: nil)
        let status = VariantSync.status(of: handWritten, master: master)
        #expect(status == .editedByHand)
        #expect(VariantSync.decisionForExplicitAdapt(status) == .askBeforeOverwriting)
        #expect(VariantSync.decisionAfterMasterEdit(status) == .none)

        let empty = VariantSnapshot(content: "  ", masterFingerprintAtGeneration: nil, generatedFingerprint: nil)
        #expect(VariantSync.status(of: empty, master: master) == .missing)
    }

    @Test func decisions() {
        #expect(VariantSync.decisionAfterMasterEdit(.masterChanged) == .regenerate)
        #expect(VariantSync.decisionAfterMasterEdit(.masterChangedAndEditedByHand) == .askBeforeOverwriting)
        #expect(VariantSync.decisionAfterMasterEdit(.upToDate) == .none)
        #expect(VariantSync.decisionForExplicitAdapt(.missing) == .regenerate)
        #expect(VariantSync.decisionForExplicitAdapt(.upToDate) == .regenerate)
        #expect(VariantSync.decisionForExplicitAdapt(.editedByHand) == .askBeforeOverwriting)
    }

    // MARK: Génération

    @Test func adaptStreamsAndReturnsFingerprints() async throws {
        let llm = FakeLLMProvider { request in
            let prompt = request.messages.last?.content ?? ""
            return prompt.contains("Groupe A") ? "  # Monotype\n\nConsigne : encre, puis doigt.  " : "?"
        }
        let adapter = VariantAdapter(llm: llm, library: repositoryTemplateLibrary(), model: "m")
        let group = LevelGroupDescription(name: "Groupe A", description: "Consignes très courtes")

        var deltas = ""
        var finished: GeneratedVariant?
        for try await event in adapter.adapt(master: master, to: group) {
            switch event {
            case let .delta(_, text): deltas += text
            case let .finished(variant): finished = variant
            default: break
            }
        }
        let variant = try #require(finished)
        #expect(variant.groupID == group.id)
        #expect(variant.content == "# Monotype\n\nConsigne : encre, puis doigt.")
        #expect(deltas.trimmingCharacters(in: .whitespaces) == variant.content)
        #expect(variant.masterFingerprint == ContentFingerprint(master))
        #expect(variant.generatedFingerprint == ContentFingerprint(variant.content))
    }

    @Test func answerIsCleanedAndNeverEmpty() async throws {
        #expect(VariantAdapter.clean("```markdown\n# Titre\n\nTexte\n```\n") == "# Titre\n\nTexte")
        #expect(VariantAdapter.clean("Texte\n```\ncode\n```") == "Texte\n```\ncode\n```")

        let adapter = VariantAdapter(llm: FakeLLMProvider { _ in "  \n" }, library: repositoryTemplateLibrary(), model: "m")
        await #expect(throws: LLMError.self) {
            for try await _ in adapter.adapt(master: master, to: LevelGroupDescription(name: "A", description: "")) {}
        }
    }

    @Test func promptCarriesGroupRulesAndSequence() async throws {
        let llm = FakeLLMProvider { _ in "Variante" }
        let adapter = VariantAdapter(
            llm: llm, library: repositoryTemplateLibrary(), model: "m", maxOutputTokens: 500, thinking: false,
            context: SeanceContext(cycle: 4, notion: "La lumière", number: 2, count: 5)
        )
        let group = try #require(LevelGroupDescription.defaults.first)
        for try await _ in adapter.adapt(master: master, to: group) {}
        let request = try #require(llm.requests.first)
        #expect(request.maxOutputTokens == 500)
        #expect(request.thinking == false)
        #expect(request.messages[0].content.contains("séance 2 sur 5 d'une séquence d'arts plastiques de cycle 4 (5e, 4e, 3e) sur la notion « La lumière »"))
        #expect(request.messages[0].content.contains("![…](…)"))
        #expect(request.messages[1].content.contains("une seule action par ligne"))
    }

    @Test func adaptAllRunsSequentiallyAndContinuesAfterFailure() async throws {
        struct Panne: Error {}
        let llm = FakeLLMProvider { request in
            let prompt = request.messages.last?.content ?? ""
            if prompt.contains("« B »") { throw Panne() }
            return "Variante"
        }
        let adapter = VariantAdapter(llm: llm, library: repositoryTemplateLibrary(), model: "m")
        let groups = ["A", "B", "C"].map { LevelGroupDescription(name: $0, description: "Niveau \($0)") }

        var finishedIDs: [UUID] = []
        var failedIDs: [UUID] = []
        var startedIDs: [UUID] = []
        for try await event in adapter.adaptAll(master: master, groups: groups) {
            switch event {
            case let .started(id): startedIDs.append(id)
            case let .finished(variant): finishedIDs.append(variant.groupID)
            case let .failed(id, _): failedIDs.append(id)
            case .delta, .thinking: break
            }
        }
        #expect(startedIDs == groups.map(\.id))
        #expect(finishedIDs == [groups[0].id, groups[2].id])
        #expect(failedIDs == [groups[1].id])
        #expect(llm.requests.count == 3)
    }
}

/// Modèle qui réfléchit sans fin, sauf si on le lui interdit.
private final class OverthinkingProvider: LLMEventStreaming, @unchecked Sendable {
    let displayName = "Factice"
    let thoughts: Int
    private let lock = NSLock()
    private var _thinking: [Bool?] = []
    var requested: [Bool?] { lock.withLock { _thinking } }

    init(thoughts: Int) { self.thoughts = thoughts }

    func events(for request: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error> {
        lock.withLock { _thinking.append(request.thinking) }
        return AsyncThrowingStream { continuation in
            if request.thinking == false {
                continuation.yield(.text("Réponse"))
                continuation.yield(.finished(stoppedAtTokenLimit: false))
            } else {
                for _ in 0..<thoughts { continuation.yield(.thinking("0123456789")) }
                continuation.yield(.finished(stoppedAtTokenLimit: true))
            }
            continuation.finish()
        }
    }

    func streamCompletion(_ request: LLMRequest) -> AsyncThrowingStream<String, Error> { AsyncThrowingStream { $0.finish() } }
    func availableModels() async throws -> [LLMModelInfo] { [] }
}

@Suite("Réflexion trop longue")
struct ThinkingGuardTests {
    private func run(_ provider: OverthinkingProvider, thinking: Bool? = nil) async throws -> (text: String, thoughts: Int, truncated: Bool?) {
        var text = "", thoughts = 0, truncated: Bool?
        let request = LLMRequest(model: "m", messages: [.user("U")], maxOutputTokens: 100, thinking: thinking)
        for try await event in provider.guardedEventStream(for: request) {
            switch event {
            case .thinking: thoughts += 1
            case let .text(chunk): text += chunk
            case let .finished(stopped): truncated = stopped
            }
        }
        return (text, thoughts, truncated)
    }

    @Test func answersDirectlyAfterTooMuchThinking() async throws {
        // Interrompue à la moitié de la limite (50 tokens, soit 200 caractères).
        let long = OverthinkingProvider(thoughts: 1000)
        let result = try await run(long)
        #expect(result.text == "Réponse")
        #expect(result.thoughts == 20)
        #expect(result.truncated == false)
        #expect(long.requested == [nil, false])

        // Terminée sans rien écrire, avant cette limite.
        let short = OverthinkingProvider(thoughts: 3)
        #expect(try await run(short).text == "Réponse")
        #expect(short.requested == [nil, false])

        // Sans réflexion : une seule demande.
        let direct = OverthinkingProvider(thoughts: 3)
        #expect(try await run(direct, thinking: false).text == "Réponse")
        #expect(direct.requested == [false])
    }
}
