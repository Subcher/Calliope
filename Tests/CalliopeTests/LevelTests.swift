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
