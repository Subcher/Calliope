import Foundation
import Testing
import AppLogic
@testable import LLMService

@Suite("Remarques de bulletin")
struct ReportRemarkTests {
    let remarks = ReportRemark.parse("- Un trimestre sérieux.\n\n• Très bon travail, continuez.", category: "Très bon travail")
        + ReportRemark.parse("Des bavardages gênent la concentration.", category: "Bavardages")

    @Test func oneRemarkPerLine() {
        #expect(remarks.map(\.text) == ["Un trimestre sérieux.", "Très bon travail, continuez.", "Des bavardages gênent la concentration."])
        #expect(ReportRemark.parse(" \n\n", category: "x").isEmpty)
    }

    @Test func closestRemarksFirstThenEachCategory() {
        #expect(ReportRemarks.select(from: remarks, for: "Lina bavarde trop.").first?.category == "Bavardages")
        // Aucun lien : une remarque de chaque catégorie d'abord.
        #expect(ReportRemarks.select(from: remarks, for: "Absent.", maxCount: 2).map(\.category) == ["Très bon travail", "Bavardages"])
        #expect(ReportRemarks.select(from: remarks, for: "Absent.", maxCharacters: 25).count == 1)
    }

    @Test func promptWithAndWithoutInstruction() throws {
        let library = repositoryTemplateLibrary()
        let full = try ReportRemarks.prompt(library: library, text: "Lina bavarde trop.", instruction: "Plus bienveillant", remarks: remarks)
        #expect(full.messages.count == 1)
        let text = full.messages[0].content
        #expect(text.contains("Lina bavarde trop."))
        #expect(text.contains("Plus bienveillant"))
        #expect(text.contains("- [Bavardages] Des bavardages gênent la concentration."))
        #expect(!text.contains("{{"))

        let bare = try ReportRemarks.prompt(library: library, text: "Bon travail.", instruction: "  ", remarks: []).messages[0].content
        #expect(!bare.contains("Demande de l'enseignant"))
        #expect(!bare.contains("l'habitude d'écrire"))
    }

    @Test func answerIsPlainText() {
        #expect(ReportRemarks.clean("« **Lina** progresse. »", original: "x") == "Lina progresse.")
        #expect(ReportRemarks.clean("Bon travail.\n\nContinuez.", original: "x") == "Bon travail. Continuez.")
        #expect(ReportRemarks.clean("A\nB", original: "a\nb") == "A\nB")
        #expect(ReportRemarks.clean("\"Oser\" et \"essayer\"", original: "x") == "\"Oser\" et \"essayer\"")
    }

    @Test func neverReplacesAnotherText() {
        #expect(SelectionMatch.isSame("Bon  travail.\n", "Bon travail."))
        #expect(!SelectionMatch.isSame("Bon travail.", "Bon travail, Lina."))
        #expect(!SelectionMatch.isSame("", " "))
    }

    @Test func floatingWindowsStayOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 100, height: 30)
        #expect(FloatingPlacement.above(CGRect(x: 400, y: 400, width: 200, height: 20), size: size, in: screen) == CGPoint(x: 450, y: 428))
        #expect(FloatingPlacement.above(CGRect(x: 0, y: 770, width: 20, height: 20), size: size, in: screen) == CGPoint(x: 0, y: 732))
        #expect(FloatingPlacement.below(CGRect(x: 400, y: 10, width: 200, height: 20), size: size, in: screen).y == 42)
        #expect(FloatingPlacement.fromAccessibility(CGRect(x: 5, y: 100, width: 50, height: 20), primaryScreenHeight: 800) == CGRect(x: 5, y: 680, width: 50, height: 20))
    }
}
