import Foundation
import Testing
@testable import AppLogic

@Suite("Menu « / »")
struct SlashMenuTests {
    @Test func triggerOnlyAtLineStart() {
        #expect(SlashMenu.trigger(in: "/", caret: NSRange(location: 1, length: 0)) == NSRange(location: 0, length: 1))
        #expect(SlashMenu.trigger(in: "Intro\n  /tit", caret: NSRange(location: 12, length: 0)) == NSRange(location: 8, length: 4))
        // Au milieu d'une ligne, après un espace tapé, ou une sélection : pas de menu.
        #expect(SlashMenu.trigger(in: "a /tit", caret: NSRange(location: 6, length: 0)) == nil)
        #expect(SlashMenu.trigger(in: "/titre 1", caret: NSRange(location: 8, length: 0)) == nil)
        #expect(SlashMenu.trigger(in: "/tit", caret: NSRange(location: 0, length: 4)) == nil)
    }

    @Test func filtering() {
        #expect(SlashCommand.matching("").count == SlashCommand.allCases.count)
        #expect(SlashCommand.matching("tit") == [.heading1, .heading2, .heading3])
        #expect(SlashCommand.matching("tâche") == [.todo])
        #expect(SlashCommand.matching("sep") == [.divider])
        #expect(SlashCommand.matching("encadre").count == 4)
        #expect(SlashCommand.matching("attention") == [.callout(.warning)])
        #expect(SlashCommand.matching("zzz").isEmpty)
    }

    @Test func blockCommandsReplaceTheSlash() {
        let text = "Intro\n/tit\nFin"
        let trigger = NSRange(location: 6, length: 4)
        let heading = SlashMenu.edit(for: .heading2, in: text, trigger: trigger)
        #expect(heading.applied(to: text) == "Intro\n## \nFin")
        #expect(heading.selection == NSRange(location: 9, length: 0))
        #expect(SlashMenu.edit(for: .todo, in: text, trigger: trigger).applied(to: text) == "Intro\n- [ ] \nFin")
        #expect(SlashMenu.edit(for: .callout(.important), in: text, trigger: trigger).applied(to: text) == "Intro\n> [!important] \nFin")
        #expect(SlashMenu.edit(for: .divider, in: text, trigger: trigger).applied(to: text) == "Intro\n***\nFin")
        #expect(SlashMenu.edit(for: .table, in: text, trigger: trigger).applied(to: text) == "Intro\n\nFin")
    }

    @Test func dividerAtTheEndAddsALine() {
        let edit = SlashMenu.edit(for: .divider, in: "/", trigger: NSRange(location: 0, length: 1))
        #expect(edit.applied(to: "/") == "***\n")
        #expect(edit.selection.location == 4)
    }

    @Test func insertBlockOnEmptyOrFullLine() {
        let empty = SlashMenu.insertBlock("![x](a.png)", in: "a\n\nb", at: 2)
        #expect(empty.applied(to: "a\n\nb") == "a\n![x](a.png)\nb")
        #expect(empty.selection.location == 14)
        let full = SlashMenu.insertBlock("![x](a.png)", in: "texte", at: 2)
        #expect(full.applied(to: "texte") == "texte\n![x](a.png)\n")
        #expect(full.selection.location == 18)
    }
}

@Suite("Blocs : tableaux, images, séparateurs, encadrés, tâches")
struct BlockTests {
    private func text(_ range: NSRange, in source: String) -> String {
        (source as NSString).substring(with: range)
    }

    @Test func detectsBlocks() {
        let source = """
        Intro
        | A | B |
        | --- | --- |
        | 1 | 2 |
        ![Monet](images/a.png)
        ***
        > [!warning] Attention
        > à l'encre
        Fin
        """
        let blocks = MarkdownStyle.blocks(in: source)
        #expect(blocks.map(\.kind) == [.table, .image(alt: "Monet", path: "images/a.png"), .divider, .callout(.warning)])
        #expect(text(blocks[0].range, in: source) == "| A | B |\n| --- | --- |\n| 1 | 2 |")
        #expect(text(blocks[3].range, in: source) == "> [!warning] Attention\n> à l'encre")
        // Les lignes d'un tableau ou d'une image ne sont pas analysées comme du texte.
        let kinds = MarkdownStyle.spans(in: source).map(\.kind)
        #expect(kinds.contains(.callout(.warning)))
        #expect(!kinds.contains(.quote))
    }

    @Test func pipesWithoutSeparatorAreNotATable() {
        #expect(MarkdownStyle.blocks(in: "| juste | du texte |").isEmpty)
    }

    @Test func tableRoundTrip() throws {
        var table = try #require(MarkdownTable(markdown: "| Matériel | Qté |\n|---|:--:|\n| Encre \\| plume | 2 |\n| Fusain |"))
        #expect(table.header == ["Matériel", "Qté"])
        #expect(table.rows == [["Encre | plume", "2"], ["Fusain", ""]])
        table.addColumn()
        table.removeRow(at: 1)
        #expect(table.markdown == """
        | Matériel       | Qté | Colonne 3 |
        | -------------- | --- | --------- |
        | Encre \\| plume | 2   |           |
        """)
        #expect(MarkdownTable(markdown: table.markdown) == table)
        #expect(MarkdownStyle.blocks(in: MarkdownTable.starter.markdown).map(\.kind) == [.table])
    }

    @Test func todoSpansAndToggle() throws {
        let source = "- [ ] Préparer l'encre\n- [x] Laver les pinceaux"
        let spans = MarkdownStyle.spans(in: source)
        #expect(spans.map(\.kind) == [.todo(checked: false), .todo(checked: true)])
        #expect(text(spans[0].markers[0], in: source) == "- [ ] ")
        #expect(text(spans[0].content, in: source) == "Préparer l'encre")
        let edit = try #require(TaskList.toggle(in: source, at: 3))
        #expect(edit.applied(to: source) == "- [x] Préparer l'encre\n- [x] Laver les pinceaux")
        #expect(InlineFormatting.blockKind(in: source, at: 8) == .todo)
        // La tâche cachée se comporte comme un titre : ⌫ au début la remet en texte.
        let tags = HiddenMarkup.tags(in: source)
        #expect(tags.first?.isPrefix == true)
    }

    @Test func calloutBlockKind() {
        let source = "> [!note] Une idée"
        #expect(InlineFormatting.blockKind(in: source, at: 12) == .callout)
        let edit = InlineFormatting.setBlock(.text, in: source, selection: NSRange(location: 12, length: 0))
        #expect(edit.applied(to: source) == "Une idée")
    }
}

@Suite("Retour dans une liste")
struct BlockContinuationTests {
    private func press(_ text: String, at location: Int) -> String? {
        BlockContinuation.continueList(in: text, selection: NSRange(location: location, length: 0))?.applied(to: text)
    }

    @Test func continuesLists() {
        #expect(press("- encre", at: 7) == "- encre\n- ")
        #expect(press("  * encre", at: 9) == "  * encre\n  * ")
        #expect(press("3. étape", at: 8) == "3. étape\n4. ")
        #expect(press("- [x] fait", at: 10) == "- [x] fait\n- [ ] ")
        #expect(press("> [!tip] Matériel", at: 17) == "> [!tip] Matériel\n> ")
        #expect(press("> citation", at: 10) == "> citation\n> ")
    }

    @Test func emptyItemLeavesTheList() {
        #expect(press("- encre\n- ", at: 10) == "- encre\n")
        #expect(press("- [ ] ", at: 6) == "")
    }

    @Test func plainLinesAndHeadingsAreNormal() {
        #expect(press("Texte", at: 5) == nil)
        #expect(press("## Titre", at: 8) == nil)
        #expect(press("- encre", at: 0) == nil)
    }
}

@Suite("Blocs d'un seul tenant : tableau, image, séparateur")
struct AtomicBlockTests {
    // « Avant » (0-4), fin de ligne (5), image (6-23), fin de ligne (24), « Après » (25-29)
    let text = "Avant\n![x](images/a.png)\nAprès"
    var blocks: [NSRange] { AtomicBlocks.ranges(in: text) }
    var image: NSRange { blocks[0] }

    @Test func caretSelectsTheWholeBlock() {
        #expect(image == NSRange(location: 6, length: 18))
        // → depuis la fin de « Avant » : l'image est sélectionnée, puis → passe à la ligne d'après.
        #expect(AtomicBlocks.adjustSelection(from: NSRange(location: 5, length: 0), to: NSRange(location: 6, length: 0), blocks: blocks, length: 30) == image)
        #expect(AtomicBlocks.adjustSelection(from: image, to: NSRange(location: 24, length: 0), blocks: blocks, length: 30) == NSRange(location: 25, length: 0))
        // ← depuis l'image sélectionnée : fin de « Avant ».
        #expect(AtomicBlocks.adjustSelection(from: image, to: NSRange(location: 6, length: 0), blocks: blocks, length: 30) == NSRange(location: 5, length: 0))
        // Ailleurs : rien ne change.
        #expect(AtomicBlocks.adjustSelection(from: NSRange(location: 0, length: 0), to: NSRange(location: 2, length: 0), blocks: blocks, length: 30) == NSRange(location: 2, length: 0))
    }

    @Test func deletingTheSelectedBlockRemovesItsLine() throws {
        let action = AtomicBlocks.action(replacing: image, with: "", in: text, blocks: blocks)
        guard case let .replace(range, replacement) = action else { Issue.record("\(action)"); return }
        #expect((text as NSString).replacingCharacters(in: range, with: replacement) == "Avant\nAprès")
    }

    @Test func typingOnABlockDoesNothing() {
        #expect(AtomicBlocks.action(replacing: image, with: "a", in: text, blocks: blocks) == .ignore)
        #expect(AtomicBlocks.action(replacing: NSRange(location: 10, length: 0), with: "a", in: text, blocks: blocks) == .ignore)
    }

    @Test func backspaceNextToABlockSelectsIt() {
        // ⌫ au début de « Après » et ⌦ à la fin de « Avant ».
        #expect(AtomicBlocks.action(replacing: NSRange(location: 24, length: 1), with: "", in: text, blocks: blocks) == .select(image))
        #expect(AtomicBlocks.action(replacing: NSRange(location: 5, length: 1), with: "", in: text, blocks: blocks) == .select(image))
        // Une ligne vide à côté disparaît normalement.
        let spaced = "Avant\n![x](images/a.png)\n\nAprès"
        #expect(AtomicBlocks.action(replacing: NSRange(location: 24, length: 1), with: "", in: spaced, blocks: AtomicBlocks.ranges(in: spaced)) == .proceed)
    }

    @Test func selectionAcrossABlockTakesItWhole() {
        let action = AtomicBlocks.action(replacing: NSRange(location: 3, length: 6), with: "", in: text, blocks: blocks)
        #expect(action == .replace(NSRange(location: 3, length: 21), with: ""))
        #expect(AtomicBlocks.action(replacing: NSRange(location: 0, length: 3), with: "", in: text, blocks: blocks) == .proceed)
    }
}

@Suite("Citations et blocs vides")
struct EmptyBlockTests {
    @Test func emptyBlocksKeepOneCharacter() {
        func anchors(_ text: String) -> [NSRange] { MarkdownStyle.emptyLineAnchors(MarkdownStyle.spans(in: text)) }
        #expect(anchors("> [!note] ") == [NSRange(location: 9, length: 1)])
        #expect(anchors("a\n> ") == [NSRange(location: 3, length: 1)])
        #expect(anchors("## ") == [NSRange(location: 2, length: 1)])
        #expect(anchors("> [!note] texte\n> ") == [NSRange(location: 17, length: 1)])
        #expect(anchors("> texte\n- [ ] \n- ").isEmpty)
    }

    @Test func neighbouringQuoteLinesShareOneBar() {
        func groups(_ text: String) -> [NSRange] { MarkdownStyle.quoteGroups(MarkdownStyle.spans(in: text)) }
        #expect(groups("> un\n> **deux**\n\n> trois") == [NSRange(location: 0, length: 15), NSRange(location: 17, length: 7)])
        #expect(groups("> [!note] encadré").isEmpty)
    }
}
