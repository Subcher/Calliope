import Foundation
import Testing
@testable import LLMService

@Suite("Construction des prompts")
struct PromptBuilderTests {
    let builder = PromptBuilder(library: repositoryTemplateLibrary())

    @Test func actionOnWholeDocument() throws {
        let document = "Idées : aquarelle, mouillé sur mouillé, ciel."
        let prompt = try builder.build(action: .structurer, selection: nil, document: document)

        #expect(prompt.messages.count == 2)
        #expect(prompt.messages[0].role == .system)
        #expect(prompt.messages[0].content.contains("arts plastiques"))
        #expect(prompt.messages[1].role == .user)
        #expect(prompt.messages[1].content.contains(document))
        #expect(prompt.messages[1].content.contains("la séance complète"))
        // Pas de sélection : le document n'est pas répété en contexte.
        #expect(!prompt.messages[1].content.contains("Pour contexte"))
        #expect(prompt.temperature == 0.4)
    }

    @Test func actionOnSelectionIncludesDocumentAsContext() throws {
        let document = "# Séance\n\nConsigne : peindre un ciel.\n\nMatériel : gouache."
        let prompt = try builder.build(action: .reformuler, selection: "  Consigne : peindre un ciel.  ", document: document)
        let user = prompt.messages[1].content
        #expect(user.contains("Consigne : peindre un ciel."))
        #expect(user.contains("un extrait de la séance"))
        #expect(user.contains("Matériel : gouache."))
    }

    @Test func blankSelectionMeansWholeDocument() throws {
        let prompt = try builder.build(action: .raccourcir, selection: "   \n", document: "Texte complet")
        #expect(prompt.messages[1].content.contains("la séance complète"))
    }

    @Test func longDocumentContextIsTruncated() throws {
        let small = PromptBuilder(library: repositoryTemplateLibrary(), maxDocumentCharacters: 50)
        let document = String(repeating: "abcdefghij", count: 20)
        let prompt = try small.build(action: .developper, selection: "abc", document: document)
        #expect(prompt.messages[1].content.contains("[…document tronqué…]"))
    }

    @Test func adaptationPromptContainsMasterAndGroup() throws {
        let prompt = try builder.buildAdaptation(
            master: "# Monotype\n\nConsigne : encrer une plaque.",
            groupName: "Groupe A",
            groupDescription: "Élèves en difficulté de lecture, consignes courtes."
        )
        let user = prompt.messages[1].content
        #expect(user.contains("Groupe A"))
        #expect(user.contains("Élèves en difficulté de lecture"))
        #expect(user.contains("Consigne : encrer une plaque."))
        #expect(user.contains("mêmes objectifs"))
    }

    @Test func requestCarriesModelAndOptions() throws {
        let prompt = try builder.build(action: .exercices, selection: nil, document: "Collage")
        let request = prompt.request(model: "gemma4:12b", contextLength: 8192)
        #expect(request.model == "gemma4:12b")
        #expect(request.contextLength == 8192)
        #expect(request.temperature == 0.8)
    }

    @Test func missingTemplateIsReported() {
        let empty = PromptBuilder(library: TemplateLibrary())
        #expect(throws: TemplateError.notFound(id: "systeme")) {
            try empty.build(action: .structurer, selection: nil, document: "x")
        }
    }
}
