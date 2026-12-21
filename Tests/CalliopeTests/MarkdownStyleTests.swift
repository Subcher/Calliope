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

    @Test func boldAndItalicTogether() {
        // Ce que la barre produit en cumulant gras et italique.
        #expect(Set(describe("Un ***lavis*** léger")) == [
            "italic: **lavis** [*|*]",
            "bold: lavis [**|**]",
        ])
        #expect(Set(describe("**gras *et italique***")) == [
            "bold: gras *et italique* [**|**]",
            "italic: et italique [*|*]",
        ])
        #expect(Set(describe("*italique **et gras***")) == [
            "italic: italique **et gras** [*|*]",
            "bold: et gras [**|**]",
        ])
        #expect(Set(describe("***gras** puis italique*")) == [
            "bold: gras [**|**]",
            "italic: **gras** puis italique [*|*]",
        ])
        #expect(Set(describe("__gras__ et _italique_")) == [
            "bold: gras [__|__]",
            "italic: italique [_|_]",
        ])
    }

    @Test func linkAddressIsNotEmphasis() {
        #expect(describe("[fiche](https://ex.org/a_b_c*d*)") == ["link: fiche [[|](https://ex.org/a_b_c*d*)]"])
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

    @Test func markersAreAlwaysHidden() {
        let source = "# Titre\nDu **gras**\nFin"
        let spans = MarkdownStyle.spans(in: source)
        #expect(MarkdownStyle.hiddenMarkers(spans).map { text($0, in: source) } == ["# ", "**", "**"])
    }

    @Test func accentsAndEmojiKeepUTF16Positions() {
        let source = "🎨 **Été** créatif"
        let bold = try! #require(MarkdownStyle.spans(in: source).first)
        #expect(text(bold.content, in: source) == "Été")
    }
}
