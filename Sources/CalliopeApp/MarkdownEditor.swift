#if os(macOS)
import AppKit
import SwiftUI
import Observation
import AppLogic
import STTService

/// Accès à l'éditeur actif depuis le reste de l'app (dictée, panneau de l'assistant).
///
/// Toutes les modifications passent par `NSTextView` (`shouldChangeText` / `didChangeText`) :
/// elles s'annulent avec ⌘Z comme une saisie normale.
@MainActor
@Observable
final class EditorProxy {
    @ObservationIgnored private(set) weak var textView: NSTextView?
    /// Longueur de la sélection (mise à jour à chaque déplacement du curseur).
    var selectionLength = 0

    var hasSelection: Bool { selectionLength > 0 }
    var isAttached: Bool { textView != nil }
    var text: String { textView?.string ?? "" }
    var selectedRange: NSRange { textView?.selectedRange() ?? NSRange(location: 0, length: 0) }

    /// Le curseur est-il dans l'éditeur de la fenêtre active ?
    var isFocused: Bool {
        guard let textView, let window = textView.window else { return false }
        return window.isKeyWindow && window.firstResponder === textView
    }

    func attach(_ textView: NSTextView) {
        if self.textView !== textView { self.textView = textView }
    }

    /// Insère une dictée au curseur (remplace la sélection éventuelle), avec l'espace qu'il faut.
    func insertDictation(_ transcript: String) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let text = TranscriptCleaner.textForInsertion(transcript, after: character(before: range.location))
        replace(range, with: text)
    }

    /// Insère un bloc (réponse de l'assistant) après la sélection, séparé par des lignes vides.
    func insertBlock(_ block: String) {
        guard let textView else { return }
        let location = NSMaxRange(textView.selectedRange())
        let text = BlockInsertion.text(block, before: character(before: location), after: character(at: location))
        replace(NSRange(location: location, length: 0), with: text)
    }

    @discardableResult
    func replace(_ range: NSRange, with text: String) -> Bool {
        guard let textView, let storage = textView.textStorage,
              NSMaxRange(range) <= storage.length,
              textView.shouldChangeText(in: range, replacementString: text)
        else { return false }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: MarkdownHighlighter.baseAttributes))
        textView.didChangeText()
        let caret = NSRange(location: range.location + (text as NSString).length, length: 0)
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(caret)
        return true
    }

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    private func character(before location: Int) -> Character? {
        guard location > 0 else { return nil }
        return character(at: location - 1)
    }

    private func character(at location: Int) -> Character? {
        guard let textView else { return nil }
        let ns = textView.string as NSString
        guard location >= 0, location < ns.length else { return nil }
        return ns.substring(with: ns.rangeOfComposedCharacterSequence(at: location)).last
    }
}

/// Éditeur Markdown fondé sur `NSTextView` (curseur, sélection, annulation, correcteur).
///
/// Les caractères de balisage (`##`, `**`, `[…](…)`…) sont cachés, sauf sur la ligne où se trouve
/// le curseur : on voit la mise en forme, et on peut retoucher le Markdown là où l'on écrit.
/// Le texte enregistré reste du Markdown.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let proxy: EditorProxy

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        // Cacher des caractères demande TextKit 1 (génération des glyphes) : lire `layoutManager`
        // fait passer la vue en TextKit 1, avant toute autre réglage.
        textView.layoutManager?.delegate = context.coordinator
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.textContainerInset = NSSize(width: 20, height: 16)
        textView.font = MarkdownHighlighter.baseFont
        textView.typingAttributes = MarkdownHighlighter.baseAttributes
        textView.string = text
        context.coordinator.restyle(textView)
        proxy.attach(textView)
        DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        proxy.attach(textView)
        if textView.string != text {
            textView.string = text
            context.coordinator.restyle(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        var parent: MarkdownEditor
        /// Lignes dont les marqueurs sont visibles (celles du curseur).
        private var activeLines = NSRange(location: NSNotFound, length: 0)

        init(parent: MarkdownEditor) {
            self.parent = parent
        }

        func restyle(_ textView: NSTextView) {
            // Pendant une saisie composée (accent circonflexe, tréma…), on ne touche à rien.
            guard !textView.hasMarkedText() else { return }
            activeLines = MarkdownStyle.activeLines(in: textView.string, selection: textView.selectedRange())
            MarkdownHighlighter.apply(to: textView, activeLines: activeLines)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            restyle(textView)
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Le curseur change de ligne : on montre ses marqueurs et on cache ceux de l'ancienne.
            let lines = MarkdownStyle.activeLines(in: textView.string, selection: textView.selectedRange())
            if lines != activeLines { restyle(textView) }

            let length = textView.selectedRange().length
            let proxy = parent.proxy
            // Différé : la sélection change aussi pendant les mises à jour de SwiftUI.
            DispatchQueue.main.async {
                if proxy.selectionLength != length { proxy.selectionLength = length }
            }
        }

        /// Glyphes : marqueurs cachés (sans largeur) et tirets de liste dessinés en « • ».
        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
            properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
            characterIndexes: UnsafePointer<Int>,
            font: NSFont,
            forGlyphRange glyphRange: NSRange
        ) -> Int {
            guard let storage = layoutManager.textStorage else { return 0 }
            let count = glyphRange.length
            var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
            var newProperties = Array(UnsafeBufferPointer(start: properties, count: count))
            var changed = false
            for index in 0..<count {
                let character = characterIndexes[index]
                guard character < storage.length else { continue }
                if storage.attribute(.markdownHidden, at: character, effectiveRange: nil) != nil {
                    newProperties[index] = .null
                    changed = true
                } else if storage.attribute(.markdownBullet, at: character, effectiveRange: nil) != nil {
                    newGlyphs[index] = MarkdownHighlighter.bulletGlyph(for: font)
                    changed = true
                }
            }
            guard changed else { return 0 }
            layoutManager.setGlyphs(newGlyphs, properties: newProperties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
            return count
        }
    }
}

extension NSAttributedString.Key {
    /// Caractère de balisage à ne pas afficher.
    static let markdownHidden = NSAttributedString.Key("CalliopeMarkdownHidden")
    /// Tiret de liste à afficher comme une puce.
    static let markdownBullet = NSAttributedString.Key("CalliopeMarkdownBullet")
}

/// Mise en forme du Markdown : titres, gras, italique, citations, listes, liens, code.
enum MarkdownHighlighter {
    static let baseFont = NSFont.systemFont(ofSize: 14)
    private static let headingSizes: [CGFloat] = [22, 19, 17, 15, 14, 14]

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraphStyle()]
    }

    private static func paragraphStyle(indent: CGFloat = 0, spacingBefore: CGFloat = 0) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 4
        paragraph.paragraphSpacingBefore = spacingBefore
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent
        return paragraph
    }

    static func apply(to textView: NSTextView, activeLines: NSRange) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string
        let whole = NSRange(location: 0, length: storage.length)
        let spans = MarkdownStyle.spans(in: text)

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: whole)
        for span in spans {
            for marker in span.markers {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: marker)
            }
            switch span.kind {
            case let .heading(level):
                let font = NSFont.boldSystemFont(ofSize: headingSizes[level - 1])
                let line = NSUnionRange(span.markers[0], span.content)
                storage.addAttribute(.font, value: font, range: line)
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(spacingBefore: level <= 2 ? 10 : 6), range: line)
            case .quote:
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.content)
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(indent: 16), range: NSUnionRange(span.markers[0], span.content))
                addTrait(.italic, to: span.content, in: storage)
            case .bullet:
                storage.addAttribute(.markdownBullet, value: true, range: span.content)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.content)
            case .rule:
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: span.content)
            case .bold:
                addTrait(.bold, to: span.content, in: storage)
            case .italic:
                addTrait(.italic, to: span.content, in: storage)
            case .code:
                storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular), range: span.content)
                storage.addAttribute(.backgroundColor, value: NSColor.quaternaryLabelColor, range: span.content)
            case .link:
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: span.content)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span.content)
            }
        }
        for marker in MarkdownStyle.hiddenMarkers(spans, activeLines: activeLines) {
            storage.addAttribute(.markdownHidden, value: true, range: marker)
        }
        storage.endEditing()

        // Les glyphes dépendent de nos attributs : on les fait régénérer.
        if let layoutManager = textView.layoutManager {
            layoutManager.invalidateGlyphs(forCharacterRange: whole, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        }
        textView.typingAttributes = baseAttributes
    }

    /// Ajoute gras ou italique sans perdre la taille (gras dans un titre, par exemple).
    private static func addTrait(_ trait: NSFontDescriptor.SymbolicTraits, to range: NSRange, in storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let font = (value as? NSFont) ?? baseFont
            let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait))
            if let styled = NSFont(descriptor: descriptor, size: font.pointSize) {
                storage.addAttribute(.font, value: styled, range: subrange)
            }
        }
    }

    static func bulletGlyph(for font: NSFont) -> CGGlyph {
        var character: UniChar = 0x2022 // •
        var glyph: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font as CTFont, &character, &glyph, 1)
        return glyph
    }
}
#endif
