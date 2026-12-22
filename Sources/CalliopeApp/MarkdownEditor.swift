#if os(macOS)
import AppKit
import SwiftUI
import Observation
import UniformTypeIdentifiers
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
    /// Menu « / » ouvert (tapé en début de ligne).
    var slashMenu: SlashMenuState?
    /// Tableau en cours de modification dans sa fenêtre.
    var tableEditing: TableEditRequest?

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

    /// Police de la sélection (`EditorFont.system` = retirer).
    func setFont(_ id: String) {
        setColor(.font(id == EditorFont.system ? nil : id))
    }

    /// Police au début de la sélection.
    var selectedFont: String? {
        guard let textView else { return nil }
        return ColorMarkup.style(in: textView.string, at: textView.selectedRange().location).font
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

    /// Modification de l'utilisateur réécrite pour ne pas abîmer un marqueur caché.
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

    func select(_ range: NSRange) {
        guard let textView, NSMaxRange(range) <= (textView.string as NSString).length else { return }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.needsDisplay = true
    }

    // MARK: Menu « / »

    func moveSlashSelection(by delta: Int) {
        guard var menu = slashMenu, !menu.commands.isEmpty else { return }
        menu.selected = (menu.selected + delta + menu.commands.count) % menu.commands.count
        slashMenu = menu
    }

    func runSelectedSlashCommand() {
        guard let menu = slashMenu, menu.commands.indices.contains(menu.selected) else { return }
        run(menu.commands[menu.selected])
    }

    /// Remplace « /… » par le bloc choisi.
    func run(_ command: SlashCommand) {
        guard let textView, let menu = slashMenu else { return }
        slashMenu = nil
        let text = textView.string
        guard let trigger = SlashMenu.trigger(in: text, caret: textView.selectedRange()),
              trigger.location == menu.trigger.location
        else { return }
        apply(SlashMenu.edit(for: command, in: text, trigger: trigger))
        switch command {
        case .table: insertTable()
        case .image: chooseImages()
        default: break
        }
        focus()
    }

    // MARK: Tableaux

    func insertTable() {
        guard let textView else { return }
        let markdown = MarkdownTable.starter.markdown
        let edit = SlashMenu.insertBlock(markdown, in: textView.string, at: NSMaxRange(textView.selectedRange()))
        apply(edit)
        let start = edit.range.location + (edit.replacement.hasPrefix("\n") ? 1 : 0)
        editTable(NSRange(location: start, length: (markdown as NSString).length))
    }

    /// Ouvre la fenêtre du tableau.
    func editTable(_ range: NSRange) {
        guard let textView else { return }
        let ns = textView.string as NSString
        guard NSMaxRange(range) <= ns.length else { return }
        let markdown = ns.substring(with: range)
        tableEditing = TableEditRequest(range: range, markdown: markdown, table: MarkdownTable(markdown: markdown) ?? .starter)
    }

    func saveTable(_ request: TableEditRequest, as table: MarkdownTable) {
        tableEditing = nil
        guard let range = locate(request) else { return }
        let markdown = table.markdown
        apply(TextEdit(range: range, replacement: markdown, selection: NSRange(location: range.location, length: (markdown as NSString).length)))
        focus()
    }

    func deleteTable(_ request: TableEditRequest) {
        tableEditing = nil
        guard let textView, let range = locate(request) else { return }
        let ns = textView.string as NSString
        let whole = NSMaxRange(range) < ns.length ? NSRange(location: range.location, length: range.length + 1) : range
        apply(TextEdit(range: whole, replacement: "", selection: NSRange(location: range.location, length: 0)))
        focus()
    }

    /// Le tableau dans le texte actuel (il a pu bouger si le texte a changé entre-temps).
    private func locate(_ request: TableEditRequest) -> NSRange? {
        guard let textView else { return nil }
        let ns = textView.string as NSString
        if NSMaxRange(request.range) <= ns.length, ns.substring(with: request.range) == request.markdown { return request.range }
        let found = ns.range(of: request.markdown)
        return found.location == NSNotFound ? nil : found
    }

    // MARK: Images

    func chooseImages() {
        guard let window = textView?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Insérer"
        panel.message = "Calliope garde une copie des images choisies."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                let urls = panel.urls
                self?.importImages(urls)
            }
        }
    }

    /// Copie les images dans le dossier de Calliope et les insère après la ligne du curseur.
    @discardableResult
    func importImages(_ urls: [URL]) -> Bool {
        let lines = urls.compactMap { url -> String? in
            guard let path = try? ImageStore.importFile(url) else { return nil }
            return "![\(ImageStore.altText(for: url))](\(path))"
        }
        return insertImageLines(lines)
    }

    @discardableResult
    func importImageData(_ data: Data, fileExtension: String) -> Bool {
        guard let path = try? ImageStore.importData(data, fileExtension: fileExtension) else { return false }
        return insertImageLines(["![Image](\(path))"])
    }

    private func insertImageLines(_ lines: [String]) -> Bool {
        guard let textView, !lines.isEmpty else { return false }
        apply(SlashMenu.insertBlock(lines.joined(separator: "\n"), in: textView.string, at: NSMaxRange(textView.selectedRange())))
        focus()
        return true
    }

    // MARK: Tâches

    func toggleTask(at location: Int) {
        guard let textView, let edit = TaskList.toggle(in: textView.string, at: location) else { return }
        let selection = textView.selectedRange()
        replace(edit.range, with: edit.replacement)
        textView.setSelectedRange(selection)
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

/// Menu « / » affiché sous la ligne du curseur.
struct SlashMenuState: Equatable {
    /// Le « / » et ce qui a été tapé après.
    var trigger: NSRange
    var commands: [SlashCommand]
    var selected = 0
    /// Ligne du « / » dans l'éditeur (origine en haut à gauche).
    var anchor: CGRect
}

/// Tableau ouvert dans sa fenêtre.
struct TableEditRequest: Identifiable {
    let id = UUID()
    /// Place et texte du tableau au moment de l'ouverture.
    let range: NSRange
    let markdown: String
    let table: MarkdownTable
}

/// Éditeur Markdown fondé sur `NSTextView` (curseur, sélection, annulation, correcteur).
///
/// Les caractères de balisage (`##`, `**`, `[…](…)`…) sont cachés : on voit la mise en forme.
/// Tableaux, images, séparateurs, encadrés et cases à cocher sont dessinés par
/// `CalliopeLayoutManager`. Le texte enregistré reste du Markdown.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let proxy: EditorProxy

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 (cacher des caractères, dessiner les blocs) : pile texte construite à la main.
        let storage = NSTextStorage()
        let layoutManager = CalliopeLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        let textView = CalliopeTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView

        layoutManager.delegate = HiddenGlyphs.shared
        textView.delegate = context.coordinator
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.onToggleTask = { [weak proxy] location in proxy?.toggleTask(at: location) }
        textView.onOpenTable = { [weak proxy] range in proxy?.editTable(range) }
        textView.onImportImages = { [weak proxy] urls in proxy?.importImages(urls) ?? false }
        textView.onImportImageData = { [weak proxy] data, ext in proxy?.importImageData(data, fileExtension: ext) ?? false }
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
        context.coordinator.observeResizing(of: textView)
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

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        private weak var textView: NSTextView?
        private var toolbarUpdate: Task<Void, Never>?
        /// « / » refermé avec Échap : le menu ne se rouvre pas pour lui.
        private var dismissedSlash: Int?
        /// Un tableau ou une image était sélectionné (pour effacer son contour).
        private var atomicWasSelected = false
        private var lastWidth: CGFloat = 0

        init(parent: MarkdownEditor) {
            self.parent = parent
        }

        func restyle(_ textView: NSTextView) {
            // Pendant une saisie composée (accent circonflexe, tréma…), on ne touche à rien.
            guard !textView.hasMarkedText() else { return }
            MarkdownHighlighter.apply(to: textView)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            restyle(textView)
            parent.text = textView.string
            parent.proxy.revision += 1
            updateSlashMenu(textView)
        }

        // MARK: Touches

        /// Menu « / » au clavier, Retour sur un bloc, listes qui continuent.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let proxy = parent.proxy
            if let menu = proxy.slashMenu {
                switch selector {
                case #selector(NSResponder.moveUp(_:)):
                    proxy.moveSlashSelection(by: -1)
                    return true
                case #selector(NSResponder.moveDown(_:)):
                    proxy.moveSlashSelection(by: 1)
                    return true
                case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                    proxy.runSelectedSlashCommand()
                    return true
                case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)):
                    dismissedSlash = menu.trigger.location
                    proxy.slashMenu = nil
                    return true
                default:
                    break
                }
            }
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            let text = textView.string
            let selection = textView.selectedRange()

            // Tableau sélectionné : Retour l'ouvre. Image ou séparateur : on passe à la ligne suivante.
            if let block = selectedAtomicBlock(in: textView) {
                if isTable(block, in: textView) {
                    proxy.editTable(block)
                } else if NSMaxRange(block) < (text as NSString).length {
                    textView.setSelectedRange(NSRange(location: NSMaxRange(block) + 1, length: 0))
                } else {
                    proxy.replace(NSRange(location: NSMaxRange(block), length: 0), with: "\n")
                }
                return true
            }
            if let edit = BlockContinuation.continueList(in: text, selection: selection) {
                proxy.apply(edit)
                return true
            }
            return false
        }

        @MainActor private func selectedAtomicBlock(in textView: NSTextView) -> NSRange? {
            let selection = textView.selectedRange()
            guard selection.length > 0, let storage = textView.textStorage, selection.location < storage.length,
                  let value = storage.attribute(.calliopeAtomic, at: selection.location, effectiveRange: nil) as? NSValue,
                  value.rangeValue == selection
            else { return nil }
            return selection
        }

        @MainActor private func isTable(_ block: NSRange, in textView: NSTextView) -> Bool {
            guard let decoration = textView.textStorage?.attribute(.calliopeDecoration, at: block.location, effectiveRange: nil) as? BlockDecoration,
                  case .table = decoration.kind
            else { return false }
            return true
        }

        // MARK: Menu « / »

        @MainActor private func updateSlashMenu(_ textView: NSTextView) {
            let proxy = parent.proxy
            let text = textView.string
            var state: SlashMenuState?
            if !textView.hasMarkedText(), let trigger = SlashMenu.trigger(in: text, caret: textView.selectedRange()) {
                if trigger.location != dismissedSlash {
                    let commands = SlashCommand.matching(SlashMenu.query(in: text, trigger: trigger))
                    if !commands.isEmpty, let anchor = anchorRect(for: trigger, in: textView) {
                        var selected = 0
                        if let current = proxy.slashMenu, current.trigger.location == trigger.location, current.commands == commands {
                            selected = current.selected
                        }
                        state = SlashMenuState(trigger: trigger, commands: commands, selected: selected, anchor: anchor)
                    }
                }
            } else {
                dismissedSlash = nil
            }
            DispatchQueue.main.async {
                if proxy.slashMenu != state { proxy.slashMenu = state }
            }
        }

        /// La ligne du « / », en coordonnées de l'éditeur (origine en haut à gauche).
        @MainActor private func anchorRect(for range: NSRange, in textView: NSTextView) -> CGRect? {
            guard let layoutManager = textView.layoutManager,
                  let container = textView.textContainer,
                  let scrollView = textView.enclosingScrollView
            else { return nil }
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let origin = textView.textContainerOrigin
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            let local = textView.convert(rect, to: scrollView)
            let top = scrollView.isFlipped ? local.minY : scrollView.bounds.height - local.maxY
            return CGRect(x: local.minX, y: top, width: max(local.width, 1), height: local.height)
        }

        // MARK: Largeur

        func observeResizing(of textView: NSTextView) {
            textView.postsFrameChangedNotifications = true
            lastWidth = textView.frame.width
            NotificationCenter.default.addObserver(
                self, selector: #selector(textViewResized(_:)),
                name: NSView.frameDidChangeNotification, object: textView
            )
        }

        /// Tableaux et images suivent la largeur de l'éditeur.
        @MainActor @objc private func textViewResized(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, abs(textView.frame.width - lastWidth) > 1 else { return }
            lastWidth = textView.frame.width
            guard textView.textStorage?.length ?? 0 > 0 else { return }
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.restyle(textView)
            }
        }

        // MARK: Marqueurs cachés

        /// Le curseur franchit les marqueurs cachés d'un seul coup.
        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            let text = textView.string
            guard !textView.hasMarkedText() else { return new }
            // Tableaux, images, séparateurs : sélectionnés d'un bloc, jamais traversés par le curseur.
            let blocks = AtomicBlocks.ranges(in: text)
            if !blocks.isEmpty {
                let adjusted = AtomicBlocks.adjustSelection(from: old, to: new, blocks: blocks, length: (text as NSString).length)
                if adjusted != new { return adjusted }
            }
            guard new.length == 0 else { return new }
            let tags = HiddenMarkup.tags(in: text)
            guard !tags.isEmpty else { return new }
            let ns = text as NSString
            let from = new.location >= NSMaxRange(old) ? NSMaxRange(old) : old.location
            var location = HiddenMarkup.adjustCaret(from: from, to: new.location, tags: tags, length: ns.length)
            if location < ns.length {
                let composed = ns.rangeOfComposedCharacterSequence(at: location)
                if composed.location < location { location = NSMaxRange(composed) }
            }
            return NSRange(location: location, length: 0)
        }

        /// Effacer ou taper contre un marqueur caché : on agit sur le texte visible, pas sur le marqueur.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            let text = textView.string
            guard let replacement = replacementString,
                  !parent.proxy.isProgrammaticEdit,
                  !textView.hasMarkedText(),
                  textView.undoManager?.isUndoing != true,
                  textView.undoManager?.isRedoing != true
            else { return true }
            let proxy = parent.proxy
            let blocks = AtomicBlocks.ranges(in: text)
            if !blocks.isEmpty {
                switch AtomicBlocks.action(replacing: range, with: replacement, in: text, blocks: blocks) {
                case .proceed:
                    break
                case .ignore:
                    NSSound.beep()
                    return false
                case let .select(block):
                    DispatchQueue.main.async { proxy.select(block) }
                    return false
                case let .replace(target, with: newText):
                    DispatchQueue.main.async { proxy.replace(target, with: newText) }
                    return false
                }
            }
            guard let plan = HiddenMarkup.plan(
                      replacing: range,
                      with: replacement,
                      caret: textView.selectedRange(),
                      tags: HiddenMarkup.tags(in: text),
                      length: (text as NSString).length
                  )
            else { return true }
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
            guard textView.selectedRange().length > 0, selectedAtomicBlock(in: textView) == nil else {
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
            scheduleToolbarUpdate(textView)
            updateSlashMenu(textView)
            // Contour d'un tableau ou d'une image sélectionné.
            let atomicSelected = selectedAtomicBlock(in: textView) != nil
            if atomicSelected || atomicWasSelected { textView.needsDisplay = true }
            atomicWasSelected = atomicSelected
            let length = textView.selectedRange().length
            let proxy = parent.proxy
            // Différé : la sélection change aussi pendant les mises à jour de SwiftUI.
            DispatchQueue.main.async {
                if proxy.selectionLength != length { proxy.selectionLength = length }
            }
        }
    }
}

/// Génération des glyphes, partagée par l'éditeur et l'export PDF.
final class HiddenGlyphs: NSObject, NSLayoutManagerDelegate {
    static let shared = HiddenGlyphs()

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
                // Police sans « • » : le tiret reste affiché.
                let bullet = MarkdownHighlighter.bulletGlyph(for: font)
                guard bullet != 0 else { continue }
                newGlyphs[index] = bullet
                changed = true
            }
        }
        guard changed else { return 0 }
        layoutManager.setGlyphs(newGlyphs, properties: newProperties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return count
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
    static var baseFont: NSFont { EditorFont.font(size: 14) }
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

    static func apply(to textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string
        let whole = NSRange(location: 0, length: storage.length)
        let spans = MarkdownStyle.spans(in: text)

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: whole)
        for span in spans {
            switch span.kind {
            case let .heading(level):
                let font = EditorFont.font(size: headingSizes[level - 1], bold: true)
                let line = NSUnionRange(span.markers[0], span.content)
                storage.addAttribute(.font, value: font, range: line)
                storage.addAttribute(.paragraphStyle, value: paragraphStyle(spacingBefore: level <= 2 ? 10 : 6), range: line)
            case .quote:
                // Marges et barre : voir `styleQuotes`.
                storage.addAttribute(.foregroundColor, value: QuoteStyle.text, range: span.content)
                addTrait(.italic, to: span.content, in: storage)
            case let .todo(checked):
                if checked {
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.content)
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.content)
                }
            case .callout:
                break // fond et marges : voir `styleBlocks`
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
                if let choice = style.font {
                    storage.enumerateAttribute(.font, in: span.content, options: []) { value, subrange, _ in
                        guard let font = value as? NSFont, !font.isFixedPitch else { return } // le code reste en police fixe
                        storage.addAttribute(.font, value: EditorFont.changing(font, to: choice), range: subrange)
                    }
                }
                if let value = style.text, let color = color(value, background: false) {
                    storage.addAttribute(.foregroundColor, value: color, range: span.content)
                }
                if let value = style.background, let color = color(value, background: true) {
                    storage.addAttribute(.backgroundColor, value: color, range: span.content)
                }
            }
        }
        for marker in MarkdownStyle.hiddenMarkers(spans) {
            storage.addAttribute(.markdownHidden, value: true, range: marker)
        }
        // Bloc vide : un caractère du marqueur reste mis en page, invisible et sans largeur, pour que
        // la ligne ait sa hauteur normale et le curseur sa place.
        for anchor in MarkdownStyle.emptyLineAnchors(spans) {
            let font = storage.attribute(.font, at: anchor.location, effectiveRange: nil) as? NSFont ?? baseFont
            let width = ((text as NSString).substring(with: anchor) as NSString).size(withAttributes: [.font: font]).width
            storage.removeAttribute(.markdownHidden, range: anchor)
            storage.addAttributes([.foregroundColor: NSColor.clear, .kern: -width], range: anchor)
        }
        // Tâches : « [ ] » reste à sa place (invisible), la case est dessinée par-dessus.
        let ns = text as NSString
        for span in spans {
            guard case let .todo(checked) = span.kind, let marker = span.markers.first else { continue }
            let open = (ns.substring(with: marker) as NSString).range(of: "[")
            guard open.location != NSNotFound else { continue }
            let box = NSRange(location: marker.location + open.location, length: 3)
            let visible = NSRange(location: box.location, length: min(4, NSMaxRange(marker) - box.location))
            storage.removeAttribute(.markdownHidden, range: visible)
            storage.addAttribute(.foregroundColor, value: NSColor.clear, range: visible)
            storage.addAttribute(.calliopeDecoration, value: BlockDecoration(.checkbox(checked: checked)), range: box)
        }
        styleQuotes(MarkdownStyle.quoteGroups(spans), storage: storage)
        styleBlocks(MarkdownStyle.blocks(in: text), in: textView, storage: storage)
        storage.endEditing()

        // Les glyphes dépendent de nos attributs : on les fait régénérer.
        if let layoutManager = textView.layoutManager {
            layoutManager.invalidateGlyphs(forCharacterRange: whole, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: whole, actualCharacterRange: nil)
        }
        textView.typingAttributes = baseAttributes
        // Les fonds et les barres débordent un peu de leurs lignes.
        textView.needsDisplay = true
    }

    /// Citations : retrait et barre verticale continue, même sur plusieurs lignes.
    private static func styleQuotes(_ groups: [NSRange], storage: NSTextStorage) {
        let ns = storage.string as NSString
        for group in groups {
            let lines = ns.lines(in: group)
            for (index, line) in lines.enumerated() {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 3
                paragraph.firstLineHeadIndent = QuoteStyle.indent
                paragraph.headIndent = QuoteStyle.indent
                paragraph.paragraphSpacingBefore = index == 0 ? 8 : 0
                paragraph.paragraphSpacing = index == lines.count - 1 ? 10 : 3
                storage.addAttribute(.paragraphStyle, value: paragraph, range: line)
            }
            storage.addAttribute(.calliopeDecoration, value: BlockDecoration(.quote), range: group)
        }
    }

    /// Encadrés (fond coloré), tableaux, images et séparateurs (dessinés à la place du texte).
    private static func styleBlocks(_ blocks: [MarkdownBlock], in textView: NSTextView, storage: NSTextStorage) {
        let ns = storage.string as NSString
        let padding = textView.textContainer?.lineFragmentPadding ?? 5
        let containerWidth = textView.textContainer?.size.width ?? 0
        let maxWidth = max(200, (containerWidth > 0 ? containerWidth : 640) - 2 * padding - 4)
        let margin = BlockDecoration.blockMargin

        for block in blocks {
            let lines = ns.lines(in: block.range)
            switch block.kind {
            case let .callout(kind):
                for (index, line) in lines.enumerated() {
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineSpacing = 3
                    paragraph.firstLineHeadIndent = 38
                    paragraph.headIndent = 38
                    paragraph.tailIndent = -12
                    paragraph.paragraphSpacingBefore = index == 0 ? CalloutStyle.padding + 6 : 0
                    paragraph.paragraphSpacing = index == lines.count - 1 ? CalloutStyle.padding + 6 : 2
                    storage.addAttribute(.paragraphStyle, value: paragraph, range: line)
                }
                storage.addAttribute(.calliopeDecoration, value: BlockDecoration(.callout(kind)), range: block.range)

            case .table, .image, .divider:
                // Le Markdown reste dans le texte mais n'est pas affiché : on dessine le bloc.
                for line in lines where line.length > 0 {
                    storage.addAttribute(.markdownHidden, value: true, range: line)
                }
                storage.removeAttribute(.markdownBullet, range: block.range)
                storage.addAttribute(.calliopeAtomic, value: NSValue(range: block.range), range: block.range)

                let decoration: BlockDecoration
                var height: CGFloat?
                switch block.kind {
                case .table:
                    let table = MarkdownTable(markdown: ns.substring(with: block.range)) ?? .starter
                    let layout = TableLayout(table: table, maxWidth: maxWidth)
                    decoration = BlockDecoration(.table(layout), blockRange: block.range)
                    height = layout.height
                case let .image(_, path):
                    let image = ImageStore.image(for: path)
                    let size = ImageStore.displaySize(of: image, maxWidth: maxWidth)
                    decoration = BlockDecoration(.image(image, path: path, size: size), blockRange: block.range)
                    height = size.height
                default:
                    decoration = BlockDecoration(.divider, blockRange: block.range)
                }
                storage.addAttribute(.calliopeDecoration, value: decoration, range: block.range)

                guard let first = lines.first else { continue }
                let paragraph = NSMutableParagraphStyle()
                if let height {
                    paragraph.minimumLineHeight = height + 2 * margin
                    paragraph.maximumLineHeight = height + 2 * margin
                } else {
                    paragraph.minimumLineHeight = 24
                    paragraph.maximumLineHeight = 24
                }
                storage.addAttribute(.paragraphStyle, value: paragraph, range: first)
                // Les autres lignes du tableau : presque sans hauteur.
                for line in lines.dropFirst() {
                    let collapsed = NSMutableParagraphStyle()
                    collapsed.minimumLineHeight = 0.1
                    collapsed.maximumLineHeight = 0.1
                    let whole = NSRange(location: line.location, length: min(line.length + 1, NSMaxRange(block.range) - line.location))
                    storage.addAttribute(.paragraphStyle, value: collapsed, range: whole)
                    storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 0.1), range: whole)
                }
            }
        }
    }

    /// Ajoute gras ou italique sans perdre la taille (gras dans un titre, par exemple).
    private static func addTrait(_ trait: NSFontDescriptor.SymbolicTraits, to range: NSRange, in storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let font = (value as? NSFont) ?? baseFont
            storage.addAttribute(.font, value: EditorFont.adding(trait, to: font), range: subrange)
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
