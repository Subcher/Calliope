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
        let hidden = MarkdownStyle.hiddenMarkers(spans)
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

    @Test func boldThenItalicThenRemoveEach() throws {
        var text = "Un mot ici"
        var selection = (text as NSString).range(of: "mot")
        for (style, expected) in [(InlineStyle.bold, "Un **mot** ici"), (.italic, "Un ***mot*** ici"),
                                  (.bold, "Un *mot* ici"), (.italic, "Un mot ici")] {
            let edit = try #require(InlineFormatting.toggle(style, in: text, selection: selection))
            text = edit.applied(to: text)
            selection = edit.selection
            #expect(text == expected)
            #expect((text as NSString).substring(with: selection) == "mot")
        }
        // Gras et italique reconnus tous les deux par l'éditeur.
        let kinds = MarkdownStyle.spans(in: "Un ***mot*** ici").map(\.kind)
        #expect(kinds.contains(.bold) && kinds.contains(.italic))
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
    var tags: [HiddenTag] { HiddenMarkup.tags(in: text) }
    var open: NSRange { tags[0].open }
    var close: NSRange { tags[0].close! }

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
        let plan = try #require(HiddenMarkup.plan(replacing: NSRange(location: caret.location - 1, length: 1), with: "", caret: caret, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["t"])
    }

    @Test func forwardDeleteBeforeTagDeletesVisibleCharacter() throws {
        let caret = NSRange(location: open.location, length: 0)
        let plan = try #require(HiddenMarkup.plan(replacing: NSRange(location: caret.location, length: 1), with: "", caret: caret, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["m"])
    }

    @Test func deletingTheWholeColoredWordRemovesTheTags() throws {
        let plan = try #require(HiddenMarkup.plan(replacing: range(of: "mot", in: text), with: "", caret: range(of: "mot", in: text), tags: tags, length: ns.length))
        #expect(plan.deletions == [tags[0].span])
    }

    @Test func selectionCuttingATagKeepsIt() throws {
        // Sélection de « ot</span>. » : on efface « ot » et « . », la balise fermante reste.
        let selection = NSRange(location: close.location - 2, length: NSMaxRange(close) + 1 - (close.location - 2))
        let plan = try #require(HiddenMarkup.plan(replacing: selection, with: "", caret: selection, tags: tags, length: ns.length))
        #expect(plan.deletions.map { ns.substring(with: $0) } == ["ot", "."])
    }

    @Test func ordinaryEditsAreLeftAlone() {
        #expect(HiddenMarkup.plan(replacing: NSRange(location: 1, length: 1), with: "", caret: NSRange(location: 2, length: 0), tags: tags, length: ns.length) == nil)
        #expect(HiddenMarkup.plan(replacing: NSRange(location: 0, length: 0), with: "x", caret: NSRange(location: 0, length: 0), tags: tags, length: ns.length) == nil)
    }
}

@Suite("Marqueurs Markdown cachés : titres et gras")
struct HiddenMarkdownTests {
    func plan(_ text: String, replacing range: NSRange, with replacement: String = "", caret: NSRange? = nil) -> String? {
        let ns = text as NSString
        let caret = caret ?? NSRange(location: NSMaxRange(range), length: 0)
        guard let plan = HiddenMarkup.plan(replacing: range, with: replacement, caret: caret, tags: HiddenMarkup.tags(in: text), length: ns.length) else {
            return nil
        }
        let result = NSMutableString(string: text)
        for deletion in plan.deletions.sorted(by: { $0.location > $1.location }) {
            result.deleteCharacters(in: deletion)
        }
        result.insert(replacement, at: plan.insertAt)
        return result as String
    }

    @Test func caretSkipsTheHeadingPrefix() {
        let text = "Intro\n## Titre"
        let tags = HiddenMarkup.tags(in: text)
        // → depuis la fin de « Intro » : début de « Titre », pas avant le « ## » caché.
        #expect(HiddenMarkup.adjustCaret(from: 5, to: 6, tags: tags, length: 14) == 9)
        // ← depuis le début de « Titre » : fin de « Intro ».
        #expect(HiddenMarkup.adjustCaret(from: 9, to: 8, tags: tags, length: 14) == 5)
    }

    @Test func caretSkipsBoldMarkers() {
        let text = "a **gras** b"
        let tags = HiddenMarkup.tags(in: text)
        // → depuis « a␣» : on passe les ** et on se retrouve après le « g ».
        #expect(HiddenMarkup.adjustCaret(from: 2, to: 3, tags: tags, length: 12) == 5)
        // ← depuis « ␣b » : avant le « s ».
        #expect(HiddenMarkup.adjustCaret(from: 10, to: 9, tags: tags, length: 12) == 7)
    }

    @Test func backspaceAtHeadingStartMakesItText() {
        let text = "Intro\n## Titre"
        #expect(plan(text, replacing: NSRange(location: 8, length: 1)) == "Intro\nTitre")
    }

    @Test func forwardDeleteBeforeHeadingJoinsItsText() {
        let text = "Intro\n## Titre"
        #expect(plan(text, replacing: NSRange(location: 5, length: 1), caret: NSRange(location: 5, length: 0)) == "IntroTitre")
    }

    @Test func typingBeforeHiddenPrefixGoesIntoTheHeading() {
        #expect(plan("## Titre", replacing: NSRange(location: 0, length: 0), with: "Le ") == "## Le Titre")
    }

    @Test func returnAtHeadingStartAddsALineAbove() {
        #expect(plan("## Titre", replacing: NSRange(location: 3, length: 0), with: "\n") == "\n## Titre")
    }

    @Test func deletingTheLastBoldCharacterRemovesItsMarkers() {
        let text = "a **g** b"
        // ⌫ juste après le « ** » fermant : on efface le « g » et ses marqueurs.
        #expect(plan(text, replacing: NSRange(location: 6, length: 1)) == "a  b")
    }

    @Test func deletingColoredBoldTextRemovesBothMarkups() {
        let text = #"<span style="color:#D44C47">**mot**</span>."#
        let word = (text as NSString).range(of: "mot")
        #expect(plan(text, replacing: word, caret: word) == ".")
    }

    @Test func deletingBoldItalicWordRemovesAllMarkers() {
        let text = "a ***mot*** b"
        let word = (text as NSString).range(of: "mot")
        #expect(plan(text, replacing: word, caret: word) == "a  b")
    }

    @Test func plainTextIsLeftAlone() {
        #expect(plan("## Titre", replacing: NSRange(location: 5, length: 1)) == nil)
        #expect(plan("## Titre", replacing: NSRange(location: 8, length: 0), with: "s") == nil)
    }
}

@Suite("Police d'un passage")
struct FontMarkupTests {
    private func applied(_ change: ColorChange, _ text: String, _ selection: NSRange? = nil) -> String? {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        return ColorMarkup.apply(change, to: text, selection: selection ?? whole)?.applied(to: text)
    }

    @Test func cssRoundTrip() {
        #expect(ColorStyle(font: "OpenDyslexic").css == "font-family:OpenDyslexic")
        #expect(ColorStyle(font: "Avenir Next").css == "font-family:'Avenir Next'")
        for font in ["OpenDyslexic", "Avenir Next", "ui-serif"] {
            #expect(ColorStyle(css: ColorStyle(text: "#D44C47", font: font).css) == ColorStyle(text: "#D44C47", font: font))
        }
        #expect(ColorStyle(css: "font-family: 'Georgia', serif").font == "Georgia")
    }

    @Test func fontAndColorShareOneTag() {
        let text = #"Un <span style="color:#D44C47">mot</span>."#
        let selection = (text as NSString).range(of: "mot")
        let result = applied(.font("OpenDyslexic"), text, selection)
        #expect(result == #"Un <span style="color:#D44C47;font-family:OpenDyslexic">mot</span>."#)
        #expect(applied(.font(nil), result!, (result! as NSString).range(of: "mot")) == text)
        #expect(ColorMarkup.style(in: result!, at: (result! as NSString).range(of: "mot").location).font == "OpenDyslexic")
        #expect(ColorMarkup.style(in: result!, at: 0).font == nil)
    }

    @Test func wholeDocumentKeepsItsBlocks() throws {
        let text = "# Titre\n- [ ] tâche\n> [!note] note\n***\n![a](Images/a.png)\n| A | B |\n| --- | --- |\n| un |  |\nfin"
        let result = try #require(applied(.font("X"), text))
        func tag(_ s: String) -> String { "<span style=\"font-family:X\">\(s)</span>" }
        #expect(result == "# \(tag("Titre"))\n- [ ] \(tag("tâche"))\n> [!note] \(tag("note"))\n***\n![a](Images/a.png)\n| \(tag("A")) | \(tag("B")) |\n| --- | --- |\n| \(tag("un")) |  |\n\(tag("fin"))")
        #expect(MarkdownStyle.blocks(in: result).map(\.kind) == MarkdownStyle.blocks(in: text).map(\.kind))
        #expect(applied(.font(nil), result) == text)
        #expect(applied(.font("X"), "***") == nil)
    }

    @Test func tableStyleIsHiddenWhileEditing() throws {
        let plain = MarkdownTable(header: ["A", "B"], rows: [["un", ""]])
        let styled = plain.applying(ColorStyle(font: "OpenDyslexic"))
        let read = try #require(MarkdownTable(markdown: styled.markdown))
        #expect(read.separatingStyle().table == plain)
        #expect(read.separatingStyle().style.font == "OpenDyslexic")
        #expect(plain.separatingStyle().style.isEmpty)
        var mixed = styled
        mixed.rows[0][1] = "sans style"
        #expect(mixed.separatingStyle().table == mixed)
    }
}
