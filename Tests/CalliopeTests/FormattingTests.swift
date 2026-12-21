import Foundation
import Testing
@testable import AppLogic

/// Sélection d'un passage (première occurrence).
private func range(of part: String, in text: String) -> NSRange {
    (text as NSString).range(of: part)
}

private func selected(_ edit: TextEdit, in text: String) -> String {
    (edit.applied(to: text) as NSString).substring(with: edit.selection)
}

@Suite("Couleurs façon Notion")
struct ColorMarkupTests {
    let red = "#D44C47"
    let yellow = "#FBF3DB"

    @Test func colorsTheSelection() throws {
        let text = "Le lavis est léger."
        let edit = try #require(ColorMarkup.apply(.text(red), to: text, selection: range(of: "lavis", in: text)))
        #expect(edit.applied(to: text) == #"Le <span style="color:#D44C47">lavis</span> est léger."#)
        #expect(selected(edit, in: text) == "lavis")
    }

    @Test func addsBackgroundToColoredTextWithoutNesting() throws {
        let text = #"Le <span style="color:#D44C47">lavis</span> est léger."#
        let edit = try #require(ColorMarkup.apply(.background(yellow), to: text, selection: range(of: "lavis", in: text)))
        #expect(edit.applied(to: text) == #"Le <span style="color:#D44C47;background-color:#FBF3DB">lavis</span> est léger."#)
    }

    @Test func partialSelectionSplitsTheSpan() throws {
        let text = #"<span style="color:#D44C47">aplat</span>"#
        let edit = try #require(ColorMarkup.apply(.text(nil), to: text, selection: range(of: "pl", in: text)))
        #expect(edit.applied(to: text) == #"<span style="color:#D44C47">a</span>pl<span style="color:#D44C47">at</span>"#)
        #expect(selected(edit, in: text) == "pl")
    }

    @Test func defaultColorRemovesTheTag() throws {
        let text = #"Un <span style="color:#D44C47">mot</span>."#
        let edit = try #require(ColorMarkup.apply(.text(nil), to: text, selection: range(of: "mot", in: text)))
        #expect(edit.applied(to: text) == "Un mot.")
    }

    @Test func neverCrossesALineBreak() throws {
        let text = "Ligne un\nLigne deux"
        let edit = try #require(ColorMarkup.apply(.text(red), to: text, selection: NSRange(location: 6, length: 8)))
        #expect(edit.applied(to: text) == #"Ligne <span style="color:#D44C47">un</span>"# + "\n" + #"<span style="color:#D44C47">Ligne</span> deux"#)
    }

    @Test func editorHidesTagsAlways() {
        let text = #"Un <span style="color:#D44C47">mot</span>"#
        let spans = MarkdownStyle.spans(in: text)
        #expect(spans.count == 1)
        #expect(spans[0].kind == .color(ColorStyle(text: red)))
        // Même avec le curseur sur la ligne, les balises restent cachées.
        let hidden = MarkdownStyle.hiddenMarkers(spans, activeLines: NSRange(location: 0, length: (text as NSString).length))
        #expect(hidden.count == 2)
    }

    @Test func paletteLookup() {
        #expect(ColorPalette.lookup("#d44c47")?.name == "Rouge")
        #expect(ColorPalette.lookup("#123456") == nil)
    }
}

@Suite("Gras, italique, barré, types de bloc")
struct InlineFormattingTests {
    @Test func boldWrapsThenUnwraps() throws {
        let text = "Étaler l'encre au rouleau."
        let bold = try #require(InlineFormatting.toggle(.bold, in: text, selection: range(of: "l'encre", in: text)))
        let once = bold.applied(to: text)
        #expect(once == "Étaler **l'encre** au rouleau.")
        #expect(InlineFormatting.isApplied(.bold, in: once, selection: bold.selection))
        let again = try #require(InlineFormatting.toggle(.bold, in: once, selection: bold.selection))
        #expect(again.applied(to: once) == text)
        #expect(selected(again, in: once) == "l'encre")
    }

    @Test func selectionIncludingMarkersUnwraps() throws {
        let text = "Un **mot** ici"
        let edit = try #require(InlineFormatting.toggle(.bold, in: text, selection: range(of: "**mot**", in: text)))
        #expect(edit.applied(to: text) == "Un mot ici")
    }

    @Test func italicInsideBoldIsNotConfused() throws {
        let text = "Un **mot** ici"
        #expect(!InlineFormatting.isApplied(.italic, in: text, selection: range(of: "mot", in: text)))
        let edit = try #require(InlineFormatting.toggle(.italic, in: text, selection: range(of: "mot", in: text)))
        #expect(edit.applied(to: text) == "Un ***mot*** ici")
    }

    @Test func trimsSpacesAndSkipsListPrefix() throws {
        let text = "- Fusain \n- Sanguine"
        let edit = try #require(InlineFormatting.toggle(.bold, in: text, selection: NSRange(location: 0, length: (text as NSString).length)))
        #expect(edit.applied(to: text) == "- **Fusain** \n- **Sanguine**")
    }

    @Test func strikethroughAndCode() throws {
        let text = "a b"
        let strike = try #require(InlineFormatting.toggle(.strikethrough, in: text, selection: range(of: "b", in: text)))
        #expect(strike.applied(to: text) == "a ~~b~~")
        let code = try #require(InlineFormatting.toggle(.code, in: text, selection: range(of: "a", in: text)))
        #expect(code.applied(to: text) == "`a` b")
    }

    @Test func caretInsertsPair() throws {
        let edit = try #require(InlineFormatting.toggle(.bold, in: "ab", selection: NSRange(location: 1, length: 0)))
        #expect(edit.applied(to: "ab") == "a****b")
        #expect(edit.selection == NSRange(location: 3, length: 0))
    }

    @Test func turnIntoHeadingAndLists() {
        let text = "- Objectif\nDécouvrir le lavis"
        #expect(InlineFormatting.blockKind(in: text, at: 3) == .bullet)
        let heading = InlineFormatting.setBlock(.heading2, in: text, selection: NSRange(location: 3, length: 0))
        #expect(heading.applied(to: text) == "## Objectif\nDécouvrir le lavis")
        #expect(heading.selection == NSRange(location: 4, length: 0))

        let all = NSRange(location: 0, length: (text as NSString).length)
        #expect(InlineFormatting.setBlock(.numbered, in: text, selection: all).applied(to: text) == "1. Objectif\n2. Découvrir le lavis")
        #expect(InlineFormatting.setBlock(.text, in: "> Citation", selection: NSRange(location: 4, length: 0)).applied(to: "> Citation") == "Citation")
    }

    @Test func emptyLineBecomesHeading() {
        let text = "Intro\n"
        let edit = InlineFormatting.setBlock(.heading1, in: text, selection: NSRange(location: 6, length: 0))
        #expect(edit.applied(to: text) == "Intro\n# ")
        #expect(edit.selection == NSRange(location: 8, length: 0))
    }
}

@Suite("Balises de couleur cachées : curseur et effacement")
struct HiddenMarkupTests {
    // « Un » + balise ouvrante (cachée) + « mot » + balise fermante (cachée) + « . »
    let text = #"Un <span style="color:#D44C47">mot</span>."#
    var ns: NSString { text as NSString }
    var tags: [ColorTag] { HiddenMarkup.tags(in: text) }
    var open: NSRange { tags[0].open }
    var close: NSRange { tags[0].close }

    @Test func caretJumpsOverTags() {
        // → depuis juste avant la balise ouvrante : on se retrouve après le « m ».
        #expect(HiddenMarkup.adjustCaret(from: open.location, to: open.location + 1, tags: tags, length: ns.length) == NSMaxRange(open) + 1)
        // ← depuis juste après la balise fermante : avant le « t ».
        #expect(HiddenMarkup.adjustCaret(from: NSMaxRange(close), to: NSMaxRange(close) - 1, tags: tags, length: ns.length) == close.location - 1)
        // Clic au milieu d'une balise : ramené à son bord.
        #expect(HiddenMarkup.adjustCaret(from: 0, to: open.location + 5, tags: tags, length: ns.length) == NSMaxRange(open))
    }

    @Test func backspaceAfterTagDeletesVisibleCharacter() throws {
        let caret = NSRange(location: NSMaxRange(close), length: 0)
        let plan = try #require(HiddenMarkup.plan(replacing: NSRange(location: caret.location - 1, length: 1), replacementIsEmpty: true, caret: caret, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["t"])
    }

    @Test func forwardDeleteBeforeTagDeletesVisibleCharacter() throws {
        let caret = NSRange(location: open.location, length: 0)
        let plan = try #require(HiddenMarkup.plan(replacing: NSRange(location: caret.location, length: 1), replacementIsEmpty: true, caret: caret, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["m"])
    }

    @Test func deletingTheWholeColoredWordRemovesTheTags() throws {
        let plan = try #require(HiddenMarkup.plan(replacing: range(of: "mot", in: text), replacementIsEmpty: true, caret: range(of: "mot", in: text), tags: tags, length: ns.length))
        #expect(plan.deletions == [tags[0].span])
    }

    @Test func selectionCuttingATagKeepsIt() throws {
        // Sélection de « ot</span>. » : on efface « ot » et « . », la balise fermante reste.
        let selection = NSRange(location: close.location - 2, length: NSMaxRange(close) + 1 - (close.location - 2))
        let plan = try #require(HiddenMarkup.plan(replacing: selection, replacementIsEmpty: true, caret: selection, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["ot", "."])
    }

    @Test func ordinaryEditsAreLeftAlone() {
        #expect(HiddenMarkup.plan(replacing: NSRange(location: 1, length: 1), replacementIsEmpty: true, caret: NSRange(location: 2, length: 0), tags: tags, length: ns.length) == nil)
        #expect(HiddenMarkup.plan(replacing: NSRange(location: 0, length: 0), replacementIsEmpty: false, caret: NSRange(location: 0, length: 0), tags: tags, length: ns.length) == nil)
    }
}
