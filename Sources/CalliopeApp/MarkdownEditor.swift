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
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let proxy: EditorProxy

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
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
        MarkdownHighlighter.apply(to: textView)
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
            MarkdownHighlighter.apply(to: textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor

        init(parent: MarkdownEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            MarkdownHighlighter.apply(to: textView)
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let length = textView.selectedRange().length
            let proxy = parent.proxy
            // Différé : la sélection change aussi pendant les mises à jour de SwiftUI.
            DispatchQueue.main.async {
                if proxy.selectionLength != length { proxy.selectionLength = length }
            }
        }
    }
}

/// Mise en valeur légère du Markdown : titres, gras, citations. Le texte reste du Markdown brut.
enum MarkdownHighlighter {
    static let baseFont = NSFont.systemFont(ofSize: 14)

    static var baseAttributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 4
        return [.font: baseFont, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    }

    private static let bold = try? NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#)

    static func apply(to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let ns = storage.string as NSString
        let whole = NSRange(location: 0, length: ns.length)
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: whole)
        ns.enumerateSubstrings(in: whole, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            let line = ns.substring(with: lineRange)
            let level = line.prefix(while: { $0 == "#" }).count
            if (1...6).contains(level), line.dropFirst(level).first == " " {
                let size: CGFloat = [22, 19, 17, 15, 14, 14][level - 1]
                storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: size), range: lineRange)
            } else if line.hasPrefix(">") {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: lineRange)
            }
        }
        bold?.enumerateMatches(in: storage.string, range: whole) { match, _, _ in
            if let range = match?.range {
                storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 14), range: range)
            }
        }
        storage.endEditing()
        textView.typingAttributes = baseAttributes
    }
}
#endif
