import Foundation
import Testing
@testable import AppLogic

@Suite("Markdown sans caractères de balisage")
struct MarkdownStyleTests {
    /// Le texte d'une plage, pour des tests lisibles.
    private func text(_ range: NSRange, in source: String) -> String {
        (source as NSString).substring(with: range)
    }

    private func describe(_ source: String) -> [String] {
        MarkdownStyle.spans(in: source).map { span in
            let markers = span.markers.map { text($0, in: source) }.joined(separator: "|")
            return "\(span.kind): \(text(span.content, in: source)) [\(markers)]"
        }
    }

    @Test func headingsQuotesAndBullets() {
        let source = "## Objectifs\n> Une citation\n- Encre\n  * Fusain\n#pas-un-titre"
        #expect(describe(source) == [
            "heading(level: 2): Objectifs [## ]",
            "quote: Une citation [> ]",
            "bullet: - []",
            "bullet: * []",
        ])
    }

    @Test func inlineStyles() {
        let source = "Le **lavis** et l'*aplat*, voir [Soulages](https://example.org) et `code **brut**`."
        #expect(Set(describe(source)) == [
            "bold: lavis [**|**]",
            "italic: aplat [*|*]",
            "link: Soulages [[|](https://example.org)]",
            "code: code **brut** [`|`]",
        ])
    }

    @Test func notItalic() {
        // Multiplication, nom_de_fichier, puce : rien d'italique.
        #expect(describe("3 * 4 * 5").isEmpty)
        #expect(describe("mon_fichier_final").isEmpty)
        #expect(describe("* puce").map { $0.hasPrefix("bullet") } == [true])
    }

    @Test func ruleIsNotABullet() {
        #expect(describe("---") == ["rule: --- []"])
        #expect(describe("- - -") == ["rule: - - - []"])
    }

    @Test func boldInsideHeading() {
        #expect(describe("# Le **fusain**") == [
            "heading(level: 1): Le **fusain** [# ]",
            "bold: fusain [**|**]",
        ])
    }

    @Test func markersStayVisibleOnTheCursorLine() {
        let source = "# Titre\nDu **gras**\nFin"
        let spans = MarkdownStyle.spans(in: source)
        // Curseur dans « Du **gras** » : seuls les marqueurs du titre sont cachés.
        let caret = NSRange(location: (source as NSString).range(of: "gras").location, length: 0)
        let active = MarkdownStyle.activeLines(in: source, selection: caret)
        #expect(text(active, in: source) == "Du **gras**\n")
        #expect(MarkdownStyle.hiddenMarkers(spans, activeLines: active).map { text($0, in: source) } == ["# "])
        // Sélection sur deux lignes : rien de caché.
        let both = MarkdownStyle.activeLines(in: source, selection: NSRange(location: 2, length: 8))
        #expect(MarkdownStyle.hiddenMarkers(spans, activeLines: both).isEmpty)
        // Curseur à la toute fin, sur « Fin » : tout est caché ailleurs.
        let end = MarkdownStyle.activeLines(in: source, selection: NSRange(location: (source as NSString).length, length: 0))
        #expect(MarkdownStyle.hiddenMarkers(spans, activeLines: end).count == 3)
    }

    @Test func accentsAndEmojiKeepUTF16Positions() {
        let source = "🎨 **Été** créatif"
        let bold = try! #require(MarkdownStyle.spans(in: source).first)
        #expect(text(bold.content, in: source) == "Été")
    }
}
