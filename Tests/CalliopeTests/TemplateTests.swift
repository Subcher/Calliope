import Foundation
import Testing
@testable import LLMService

@Suite("Templates de prompts")
struct TemplateTests {
    @Test func parsesHeaderAndBody() throws {
        let source = """
        ---
        titre: Structurer en séance
        description: "Met en forme"
        temperature: 0,4
        auteur: moi
        ---
        Bonjour {{nom}} !
        """
        let template = try PromptTemplate.parse(id: "structurer", source: source)
        #expect(template.title == "Structurer en séance")
        #expect(template.summary == "Met en forme")
        #expect(template.temperature == 0.4)
        #expect(template.metadata["auteur"] == "moi")
        #expect(template.body == "Bonjour {{nom}} !")
        #expect(template.requiredVariables == ["nom"])
    }

    @Test func templateWithoutHeaderUsesIDAsTitle() throws {
        let template = try PromptTemplate.parse(id: "libre", source: "Texte : {{texte}}")
        #expect(template.title == "libre")
        #expect(template.temperature == nil)
        #expect(try template.render(["texte": "abc"]) == "Texte : abc")
    }

    @Test func conditionalBlocksAreKeptOnlyWhenVariableIsPresent() throws {
        let template = try PromptTemplate.parse(id: "t", source: """
        Début {{texte}}

        {{#si document}}
        Contexte : {{document}}
        {{/si}}

        Fin
        """)
        // `document` est dans un bloc conditionnel : il n'est pas obligatoire.
        #expect(template.requiredVariables == ["texte"])

        let without = try template.render(["texte": "A"])
        #expect(without == "Début A\n\nFin")

        let with = try template.render(["texte": "A", "document": "DOC"])
        #expect(with.contains("Contexte : DOC"))

        let blank = try template.render(["texte": "A", "document": "   "])
        #expect(!blank.contains("Contexte"))
    }

    @Test func missingVariablesAreReported() throws {
        let template = try PromptTemplate.parse(id: "t", source: "{{a}} et {{b}}")
        #expect(throws: TemplateError.missingVariables(id: "t", names: ["a", "b"])) {
            try template.render([:])
        }
    }

    @Test func malformedTemplatesAreRejected() {
        #expect(throws: TemplateError.unterminatedHeader(id: "x")) {
            try PromptTemplate.parse(id: "x", source: "---\ntitre: a\nCorps")
        }
        #expect(throws: TemplateError.unbalancedBlock(id: "x")) {
            try PromptTemplate.parse(id: "x", source: "{{#si a}} sans fin")
        }
        #expect(throws: TemplateError.unbalancedBlock(id: "x")) {
            try PromptTemplate.parse(id: "x", source: "fin orpheline {{/si}}")
        }
        #expect(throws: TemplateError.invalidTemperature(id: "x", value: "chaud")) {
            try PromptTemplate.parse(id: "x", source: "---\ntemperature: chaud\n---\nCorps")
        }
        #expect(throws: TemplateError.invalidHeaderLine(id: "x", line: "pas de deux-points")) {
            try PromptTemplate.parse(id: "x", source: "---\npas de deux-points\n---\nCorps")
        }
    }

    @Test func nonVariableBracesAreKeptVerbatim() throws {
        let template = try PromptTemplate.parse(id: "t", source: "JSON : {{ \"a\": 1 }} et {{texte}}")
        #expect(try template.render(["texte": "x"]) == "JSON : {{\"a\": 1}} et x")
    }

    @Test func storeSeedsWithoutOverwritingUserEdits() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("calliope-tests-\(UUID().uuidString)")
        let seed = base.appendingPathComponent("seed")
        let user = base.appendingPathComponent("user")
        try fm.createDirectory(at: seed, withIntermediateDirectories: true)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        try "Par défaut A".write(to: seed.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "Par défaut B".write(to: seed.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        try "Doc".write(to: seed.appendingPathComponent("_LISEZMOI.md"), atomically: true, encoding: .utf8)
        try "Version modifiée".write(to: user.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "---\ncassé".write(to: user.appendingPathComponent("c.md"), atomically: true, encoding: .utf8)

        let store = TemplateStore(directory: user)
        let added = try store.seedMissingTemplates(from: seed)
        #expect(added == ["_LISEZMOI", "b"])

        let library = store.load()
        #expect(try library.template("a").body == "Version modifiée")
        #expect(try library.template("b").body == "Par défaut B")
        #expect(library.templates["_LISEZMOI"] == nil)
        #expect(library.problems["c"] != nil)
        #expect(throws: TemplateError.self) { try library.template("c") }
    }

    /// Les templates livrés dans le dépôt doivent tous être valides et utiliser les bonnes variables.
    @Test func repositoryTemplatesAreValid() throws {
        let library = repositoryTemplateLibrary()
        #expect(library.problems.isEmpty, "Templates invalides : \(library.problems)")

        let system = try library.template(PromptBuilder.systemTemplateID)
        #expect(system.requiredVariables.isEmpty)

        for action in LLMAction.allCases {
            let template = try library.template(action.templateID)
            #expect(template.requiredVariables.isSubset(of: ["texte", "portee"]), "\(action): \(template.requiredVariables)")
            #expect(template.temperature != nil)
        }
        #expect(try library.template(PromptBuilder.adaptationTemplateID).requiredVariables
            == ["seance_maitre", "groupe_nom", "groupe_description"])
        #expect(try library.template(PromptBuilder.researchTemplateID).requiredVariables == ["requete", "sources"])
    }
}
