import Foundation
import Testing
@testable import LLMService

@Suite("Programme scolaire")
struct SchoolProgramTests {
    private func cycle4() throws -> SchoolProgram {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Programmes/cycle-4.md")
        return SchoolProgram(markdown: try String(contentsOf: file, encoding: .utf8))
    }

    @Test func nothingIsMissing() throws {
        let program = try cycle4()
        #expect(program.skills.count == 20)
        #expect(Set(program.skills.map(\.domain)).count == 4)
        #expect(program.questions.count == 16)
        #expect(Set(program.questions.map(\.theme)).count == 3)
        #expect(program.examples.count == 19)
        #expect(program.introduction.hasPrefix("L’enseignement des arts plastiques"))
        #expect(program.skills.last?.id == "4.5")
        #expect(program.skills.last?.text == "Prendre part au débat suscité par le fait artistique.")
        #expect(program.questions.first?.title == "La ressemblance")
        #expect(program.questions.allSatisfy { !$0.text.isEmpty && !$0.text.contains("{") && !$0.title.contains("*") })
    }

    @Test func linksAreValid() throws {
        let program = try cycle4()
        let ids = Set(program.questions.map(\.id))
        #expect(program.questions.allSatisfy { !$0.notions.isEmpty })
        #expect(program.examples.allSatisfy { !$0.questions.isEmpty && ids.isSuperset(of: $0.questions) })
        // Chaque questionnement a au moins un exemple, chaque notion au moins trois questionnements.
        #expect(ids == Set(program.examples.flatMap(\.questions)))
        for notion in ArtNotion.allCases { #expect(program.questions(for: notion, theme: "").count >= 3) }
    }

    @Test func themeComesFirst() throws {
        let program = try cycle4()
        #expect(program.questions(for: .matiere, theme: "Détournements d'objets du quotidien").first?.title == "L’objet comme matériau en art")
        #expect(program.questions(for: .couleur, theme: "").map(\.id) == ["1.1", "1.4", "2.3"])
    }
}
