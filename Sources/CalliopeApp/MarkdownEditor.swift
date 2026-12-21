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
    /// Cadre de la sélection dans l'éditeur (origine en haut à gauche), pour placer la barre de
    /// mise en forme ; `nil` sans sélection ou si elle n'est pas visible.
    var selectionFrame: CGRect?
    /// Augmente à chaque modification du texte (pour rafraîchir l'état de la barre).
    var revision = 0
    /// Modification faite par Calliope : pas de protection des balises cachées.
    @ObservationIgnored private(set) var isProgrammaticEdit = false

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
        isProgrammaticEdit = true
        defer { isProgrammaticEdit = false }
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

    // MARK: Mise en forme (barre flottante et menu Format)

    func apply(_ edit: TextEdit?) {
        guard let edit, let textView, replace(edit.range, with: edit.replacement) else { return }
        textView.setSelectedRange(edit.selection)
    }

    func toggle(_ style: InlineStyle) {
        guard let textView else { return }
        apply(InlineFormatting.toggle(style, in: textView.string, selection: textView.selectedRange()))
    }

    func setBlock(_ kind: BlockKind) {
        guard let textView else { return }
        apply(InlineFormatting.setBlock(kind, in: textView.string, selection: textView.selectedRange()))
    }

    func setColor(_ change: ColorChange) {
        guard let textView else { return }
        apply(ColorMarkup.apply(change, to: textView.string, selection: textView.selectedRange()))
    }

    func isApplied(_ style: InlineStyle) -> Bool {
        guard let textView else { return false }
        return InlineFormatting.isApplied(style, in: textView.string, selection: textView.selectedRange())
    }

    var blockKind: BlockKind {
        guard let textView else { return .text }
        return InlineFormatting.blockKind(in: textView.string, at: textView.selectedRange().location)
    }

    /// Modification de l'utilisateur réécrite pour ne pas abîmer une balise de couleur cachée.
    func perform(_ plan: HiddenMarkup.Plan, inserting text: String) {
        guard let textView else { return }
        let ns = textView.string as NSString
        for deletion in plan.deletions.sorted(by: { $0.location > $1.location }) {
            replace(ns.rangeOfComposedCharacterSequences(for: deletion), with: "")
        }
        if !text.isEmpty { replace(NSRange(location: plan.insertAt, length: 0), with: text) }
        textView.setSelectedRange(NSRange(location: plan.insertAt + (text as NSString).length, length: 0))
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
        proxy.selectionFrame = nil
        context.coordinator.observeScrolling(of: scrollView, textView: textView)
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
        private weak var textView: NSTextView?
        private var toolbarUpdate: Task<Void, Never>?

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
            parent.proxy.revision += 1
        }

        // MARK: Balises de couleur cachées

        /// Le curseur franchit les balises cachées d'un seul coup.
        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            let text = textView.string
            guard new.length == 0, !textView.hasMarkedText(), text.contains("<span") else { return new }
            let ns = text as NSString
            let from = new.location >= NSMaxRange(old) ? NSMaxRange(old) : old.location
            var location = HiddenMarkup.adjustCaret(from: from, to: new.location, tags: HiddenMarkup.tags(in: text), length: ns.length)
            if location < ns.length {
                let composed = ns.rangeOfComposedCharacterSequence(at: location)
                if composed.location < location { location = NSMaxRange(composed) }
            }
            return NSRange(location: location, length: 0)
        }

        /// Effacer ou taper contre une balise cachée : on agit sur le texte visible, pas sur la balise.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            let text = textView.string
            guard let replacement = replacementString,
                  !parent.proxy.isProgrammaticEdit,
                  !textView.hasMarkedText(),
                  textView.undoManager?.isUndoing != true,
                  textView.undoManager?.isRedoing != true,
                  text.contains("<span"),
                  let plan = HiddenMarkup.plan(
                      replacing: range,
                      replacementIsEmpty: replacement.isEmpty,
                      caret: textView.selectedRange(),
                      tags: HiddenMarkup.tags(in: text),
                      length: (text as NSString).length
                  )
            else { return true }
            let proxy = parent.proxy
            DispatchQueue.main.async { proxy.perform(plan, inserting: replacement) }
            return false
        }

        // MARK: Barre de mise en forme

        func observeScrolling(of scrollView: NSScrollView, textView: NSTextView) {
            self.textView = textView
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(viewMoved(_:)),
                name: NSView.boundsDidChangeNotification, object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self, selector: #selector(viewMoved(_:)),
                name: NSView.frameDidChangeNotification, object: scrollView
            )
        }

        @MainActor @objc private func viewMoved(_ notification: Notification) {
            guard let textView, parent.proxy.selectionFrame != nil else { return }
            updateToolbarFrame(textView)
        }

        /// Place la barre peu après la fin de la sélection (pas pendant qu'on glisse la souris).
        @MainActor private func scheduleToolbarUpdate(_ textView: NSTextView) {
            toolbarUpdate?.cancel()
            guard textView.selectedRange().length > 0 else {
                if parent.proxy.selectionFrame != nil { parent.proxy.selectionFrame = nil }
                return
            }
            toolbarUpdate = Task { @MainActor [weak self, weak textView] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, let textView else { return }
                self.updateToolbarFrame(textView)
            }
        }

        @MainActor private func updateToolbarFrame(_ textView: NSTextView) {
            let proxy = parent.proxy
            let range = textView.selectedRange()
            guard range.length > 0,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer,
                  let scrollView = textView.enclosingScrollView
            else {
                proxy.selectionFrame = nil
                return
            }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let origin = textView.textContainerOrigin
            let whole = layoutManager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            let first = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphs.location, length: 1), in: container).offsetBy(dx: origin.x, dy: origin.y)
            guard whole.intersects(textView.visibleRect) else {
                proxy.selectionFrame = nil
                return
            }
            let rect = NSRect(x: first.minX, y: whole.minY, width: whole.maxX - first.minX, height: whole.height)
            let local = textView.convert(rect, to: scrollView)
            let top = scrollView.isFlipped ? local.minY : scrollView.bounds.height - local.maxY
            proxy.selectionFrame = CGRect(x: local.minX, y: top, width: local.width, height: local.height)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Le curseur change de ligne : on montre ses marqueurs et on cache ceux de l'ancienne.
            let lines = MarkdownStyle.activeLines(in: textView.string, selection: textView.selectedRange())
            if lines != activeLines { restyle(textView) }

            scheduleToolbarUpdate(textView)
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

extension NSColor {
    /// « #RRGGBB » (ou « RRGGBB »).
    convenience init?(hex: String) {
        let digits = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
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
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.content)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.content)
            case let .color(style):
                if let value = style.text, let color = color(value, background: false) {
                    storage.addAttribute(.foregroundColor, value: color, range: span.content)
                }
                if let value = style.background, let color = color(value, background: true) {
                    storage.addAttribute(.backgroundColor, value: color, range: span.content)
                }
            }
        }
        // Les marqueurs restent discrets, même dans un passage coloré.
        for span in spans where !span.alwaysHidden {
            for marker in span.markers {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: marker)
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

    /// Couleur affichée pour une valeur enregistrée : celles de la palette ont une variante
    /// pour le mode sombre ; les autres (« #RRGGBB ») sont affichées telles quelles.
    static func color(_ value: String, background: Bool) -> NSColor? {
        if let entry = ColorPalette.lookup(value), let light = NSColor(hex: entry.light), let dark = NSColor(hex: entry.dark) {
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }
        return NSColor(hex: value)
    }

    static func bulletGlyph(for font: NSFont) -> CGGlyph {
        var character: UniChar = 0x2022 // •
        var glyph: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font as CTFont, &character, &glyph, 1)
        return glyph
    }
}
#endif
