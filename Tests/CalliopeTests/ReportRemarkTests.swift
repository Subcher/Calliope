#if canImport(CoreGraphics)
import CoreGraphics
#endif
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

@Suite("Appréciation de la classe")
struct ClassRemarkTests {
    private func row(_ name: String, _ grade: String, _ remark: PageNode) -> PageNode {
        PageNode(.container, "", [
            PageNode(.container, "", [PageNode(.text, name)]),
            PageNode(.container, "", [PageNode(.text, grade)]),
            PageNode(.container, "", [remark]),
        ])
    }

    private func page(_ rows: [PageNode]) -> PageNode {
        PageNode(.container, "", [
            PageNode(.container, "", [PageNode(.control, "Saisir les remarques de la classe ici."), PageNode(.text, "Bulletin du premier trimestre de la classe")]),
            PageNode(.container, "", [row("Élève", "Moyenne", PageNode(.text, "Appréciation"))] + rows),
            PageNode(.container, "", [PageNode(.text, "Classe"), PageNode(.field, "Un groupe agréable et curieux cette année.")]),
        ])
    }

    private var rows: [PageNode] {
        [
            row("DUPONT Lina", "14,5", PageNode(.text, "Travail sérieux et régulier.")),
            row("MARTIN Noé", "9", PageNode(.text, "Des bavardages gênent le travail.")),
            row("PETIT Zoé", "17", PageNode(.text, "Excellent")),
            row("ROUX Sam", "12", PageNode(.text, "")),
            row("BLANC Ana", "11", PageNode(.container, "", [PageNode(.text, "En progrès."), PageNode(.text, "Continuez ainsi.")])),
            row("NOIR Tom", "14", PageNode(.text, "Travail sérieux et régulier.")),
        ]
    }

    @Test func findsTheRemarkColumn() {
        let found = PageRemarks.extract(from: page(rows))
        let students = found.filter(\.isLikely)
        // « Excellent » n'est pas une phrase, mais il est dans la bonne colonne.
        #expect(students.map(\.label) == ["DUPONT Lina", "MARTIN Noé", "PETIT Zoé", "BLANC Ana", "NOIR Tom"])
        #expect(students.map(\.text)[2] == "Excellent")
        #expect(students.map(\.text)[3] == "En progrès. Continuez ainsi.")
        // Le reste de la page est proposé sans être coché ; les boutons et l'en-tête, jamais.
        #expect(found.filter { !$0.isLikely }.map(\.text) == [
            "Bulletin du premier trimestre de la classe", "Un groupe agréable et curieux cette année.",
        ])
        #expect(PageRemarks.extract(from: PageNode(.container)).isEmpty)
    }

    /// Deux colonnes de phrases : celle dont l'en-tête est demandé, même moins remplie que l'autre.
    @Test func followsTheRequestedHeader() {
        func text(_ text: String, x: Double, y: Double) -> PageNode {
            PageNode(.container, "", [PageNode(.text, text, frame: CGRect(x: x, y: y, width: 200, height: 20))])
        }
        let headers = PageNode(.container, "", [
            PageNode(.control, "", [PageNode(.text, "Appréciation du professeur", frame: CGRect(x: 300, y: 0, width: 150, height: 20))]),
            PageNode(.control, "Appréciations générales", frame: CGRect(x: 650, y: 0, width: 100, height: 20)),
        ])
        let rows = (1...4).map { index in
            PageNode(.container, "", [
                PageNode(.control, "Élève \(index)"),
                text("Bon travail en classe.", x: 300, y: Double(index) * 30),
                text(index < 4 ? "Un bon trimestre \(index)." : "Bien", x: 600, y: Double(index) * 30),
            ])
        }
        // Le menu du haut contient aussi ces mots, au-dessus de l'autre colonne.
        let menu = PageNode(.control, "Appréciations générales", frame: CGRect(x: 300, y: -50, width: 150, height: 20))
        let page = PageNode(.container, "", [menu, headers, PageNode(.container, "", rows)])
        let general = PageRemarks.extract(from: page, headers: ["appreciations generales"]).filter(\.isLikely)
        #expect(general.map(\.text) == ["Un bon trimestre 1.", "Un bon trimestre 2.", "Un bon trimestre 3.", "Bien"])
        #expect(general.first?.label == "Élève 1")
        // En-tête absent : la colonne la plus remplie, comme avant.
        #expect(PageRemarks.extract(from: page, headers: ["inconnu"]).filter(\.isLikely).allSatisfy { $0.text == "Bon travail en classe." })
    }

    @Test func studentPrompt() throws {
        let remarks = [ReportRemark(category: "Classe", text: "Classe dynamique."), ReportRemark(category: "Bavardages", text: "Trop de bavardages.")]
        let text = try ReportRemarks.summaryPrompt(
            .eleve, library: repositoryTemplateLibrary(), lines: ["Maths : bavarde trop."], instruction: "Encourageant", remarks: remarks
        ).messages[0].content
        #expect(text.contains("- Maths : bavarde trop."))
        #expect(text.contains("Encourageant"))
        #expect(text.contains("Trop de bavardages."))
        #expect(!text.contains("Classe dynamique."))
        #expect(!text.contains("{{"))
    }

    @Test func rereadingAddsOnlyMissingRemarks() {
        let a = DetectedRemark(text: "Bon travail."), b = DetectedRemark(text: "En progrès.")
        #expect(PageRemarks.additions([a, a, b], to: [a]) == [a, b])
        #expect(PageRemarks.additions([a], to: [a, b]).isEmpty)
        #expect(PageRemarks.isSamePage(["a", "b", "c"], shown: ["a", "b", "x"]))
        #expect(!PageRemarks.isSamePage(["a", "b"], shown: ["a", "x"]))
    }

    @Test func classPrompt() throws {
        let remarks = [ReportRemark(category: "Classe", text: "Classe dynamique."), ReportRemark(category: "Bavardages", text: "Trop bavard.")]
        let text = try ReportRemarks.summaryPrompt(
            .classe, library: repositoryTemplateLibrary(), lines: ["Bon travail.", "En progrès."], instruction: "", remarks: remarks
        ).messages[0].content
        #expect(text.contains("pour 2 élèves"))
        #expect(text.contains("- Bon travail.\n- En progrès."))
        #expect(text.contains("Classe dynamique."))
        #expect(!text.contains("Trop bavard."))
        #expect(!text.contains("Demande de l'enseignant"))
        #expect(!text.contains("{{"))
        // Trop long : chaque remarque est raccourcie, aucune n'est oubliée.
        let long = try ReportRemarks.summaryPrompt(
            .classe, library: repositoryTemplateLibrary(), lines: ["aaaaaaaaaa", "bbbbbbbbbb"], instruction: "", remarks: [], maxCharacters: 10
        ).messages[0].content
        #expect(long.contains("- aaaaa\n- bbbbb\n"))
    }
}
