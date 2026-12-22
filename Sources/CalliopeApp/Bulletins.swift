#if os(macOS)
import AppKit
import Observation
import SwiftData
import SwiftUI
import AppLogic
import LLMService
import Persistence

/// Aide aux bulletins, par-dessus les autres apps : bulle déplaçable, bouton au-dessus de la
/// sélection, fenêtre de reformulation et liste de remarques.
///
/// Les fenêtres sont des panneaux « non activants » : Safari reste l'app active, et Pronote garde
/// son champ ouvert.
@MainActor
final class BulletinAssistant: NSObject {
    let rewriter = RemarkRewriter()

    private weak var app: AppModel?
    private var container: ModelContainer?
    private let watcher = SelectionWatcher()
    private var bubble: NSPanel?
    private var selectionButton: NSPanel?
    private var rewritePanel: NSPanel?
    private var remarksPanel: NSPanel?
    /// Sélection à laquelle se rapporte le bouton affiché.
    private var offered: CapturedSelection?
    /// Texte en cours de reformulation.
    private var target: CapturedSelection?

    private static let bubbleSize = NSSize(width: 52, height: 52)
    private static let bubblePositionKey = "positionDeLaBulle"

    func start(app: AppModel, container: ModelContainer) {
        self.app = app
        self.container = container
        watcher.onSelection = { [weak self] in self?.offer($0) }
        watcher.onDismiss = { [weak self] in self?.hideSelectionButton() }
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSApplication.didChangeScreenParametersNotification] {
            center.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        settingsDidChange()
    }

    /// Réglages modifiés, ou autorisation Accessibilité accordée.
    func settingsDidChange() {
        guard let app else { return }
        if app.settings.selectionButtonEnabled { watcher.start() } else { watcher.stop() }
        refresh()
    }

    @objc private func frontAppChanged() {
        watcher.cancel()
        hideSelectionButton()
    }

    @objc private func refresh() {
        guard let app, app.settings.bubbleEnabled, !NSApp.isActive else {
            bubble?.orderOut(nil)
            return
        }
        showBubble()
    }

    // MARK: Bulle

    private func showBubble() {
        let panel = bubble ?? makeBubble()
        bubble = panel
        // Un écran débranché ne doit pas emporter la bulle.
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(panel.frame) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(FloatingPlacement.clamped(panel.frame.origin, size: panel.frame.size, in: area))
        }
        panel.orderFrontRegardless()
    }

    private func makeBubble() -> NSPanel {
        let panel = Self.overlay(size: Self.bubbleSize)
        let view = BubbleView(frame: NSRect(origin: .zero, size: Self.bubbleSize))
        view.toolTip = "Calliope : cliquez pour le menu, glissez pour déplacer"
        view.onClick = { [weak self] view in self?.popUpMenu(from: view) }
        view.onMoved = { origin in
            UserDefaults.standard.set(NSStringFromPoint(origin), forKey: Self.bubblePositionKey)
        }
        panel.contentView = view
        panel.allowsToolTipsWhenApplicationIsInactive = true
        if let saved = UserDefaults.standard.string(forKey: Self.bubblePositionKey) {
            panel.setFrameOrigin(NSPointFromString(saved))
        } else if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.maxX - Self.bubbleSize.width - 24, y: area.minY + 120))
        }
        return panel
    }

    private func popUpMenu(from view: NSView) {
        hideSelectionButton()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add("Reformuler la sélection", "sparkles", #selector(rewriteFromMenu))
        add("Mes remarques…", "text.bubble", #selector(showRemarks))
        add(app?.dictation.phase == .listening ? "Arrêter la dictée" : "Dicter", "mic", #selector(toggleDictation))
        menu.addItem(.separator())
        add("Ouvrir Calliope", "macwindow", #selector(openCalliope))
        add("Masquer la bulle", "eye.slash", #selector(hideBubble))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    @objc private func rewriteFromMenu() {
        guard PasteInserter.isTrusted else {
            app?.requestAccessibility()
            return
        }
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        hideRemarks()
        Task {
            // Le menu doit être refermé avant de lire la sélection.
            try? await Task.sleep(for: .milliseconds(150))
            openRewriter(await SelectionReader.readOrCopy(from: front))
        }
    }

    @objc private func toggleDictation() { app?.dictation.toggle() }

    /// Comme un clic dans le Dock : rouvre la fenêtre si elle était fermée.
    @objc private func openCalliope() {
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func hideBubble() { app?.settings.bubbleEnabled = false }

    // MARK: Bouton au-dessus de la sélection

    private func offer(_ selection: CapturedSelection) {
        guard !NSApp.isActive else { return }
        offered = selection
        let panel = selectionButton ?? makeSelectionButton()
        selectionButton = panel
        let mouse = NSEvent.mouseLocation
        let bounds = selection.bounds ?? CGRect(x: mouse.x, y: mouse.y, width: 1, height: 16)
        panel.setFrameOrigin(FloatingPlacement.above(bounds, size: panel.frame.size, in: Self.visibleArea(near: bounds)))
        panel.orderFrontRegardless()
    }

    private func hideSelectionButton() {
        selectionButton?.orderOut(nil)
        offered = nil
    }

    private func makeSelectionButton() -> NSPanel {
        let content = FloatingHostingView(rootView: SelectionButtonView { [weak self] in
            guard let self, let selection = self.offered else { return }
            self.hideSelectionButton()
            self.openRewriter(selection)
        })
        let panel = Self.overlay(size: content.fittingSize)
        panel.contentView = content
        return panel
    }

    // MARK: Fenêtre de reformulation

    private func openRewriter(_ selection: CapturedSelection?) {
        target = selection
        rewriter.reset(original: selection?.text ?? "")
        if selection == nil {
            rewriter.notice = "Aucun texte sélectionné. Sélectionnez la remarque, puis recommencez."
        }
        let panel = rewritePanel ?? makeRewritePanel()
        rewritePanel = panel
        let mouse = NSEvent.mouseLocation
        let bounds = selection?.bounds ?? CGRect(x: mouse.x, y: mouse.y, width: 1, height: 16)
        panel.setFrameOrigin(FloatingPlacement.below(bounds, size: panel.frame.size, in: Self.visibleArea(near: bounds)))
        panel.orderFrontRegardless()
    }

    private func makeRewritePanel() -> NSPanel {
        let panel = Self.window(title: "Reformuler la remarque", size: NSSize(width: 500, height: 500))
        // Le clavier ne quitte Pronote que si l'on clique dans un champ de cette fenêtre.
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = FloatingHostingView(rootView: RewriteView(
            rewriter: rewriter,
            onGenerate: { [weak self] in self?.generate() },
            onReplace: { [weak self] in self?.replace() },
            onShowRemarks: { [weak self] in self?.showRemarks() }
        ))
        panel.delegate = self
        return panel
    }

    private func generate() {
        guard let app, let container else { return }
        guard !app.isBusy else {
            rewriter.notice = "Calliope écrit déjà un texte. Attendez la fin, puis recommencez."
            return
        }
        let settings = app.settings, model = app.llmModel
        rewriter.run(
            library: app.templates,
            remarks: CategorieRemarques.allRemarks(in: container.mainContext),
            provider: app.provider
        ) { prompt in
            // Sans réflexion : une remarque est courte, et la réponse doit arriver vite.
            prompt.request(model: model, contextLength: settings.llmContextLength, maxOutputTokens: 1024, thinking: false)
        }
    }

    /// Remplace la remarque dans le navigateur, seulement si elle est toujours sélectionnée.
    private func replace() {
        guard let target else { return }
        let text = rewriter.proposal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        rewritePanel?.orderOut(nil)
        hideRemarks()
        Task {
            if !target.app.isActive { target.app.activate(options: []) }
            // Le clavier revient au navigateur.
            try? await Task.sleep(for: .milliseconds(250))
            // Une fenêtre de Calliope qui garde le clavier recevrait le texte à la place de Pronote.
            guard target.app.isActive, NSApp.keyWindow == nil, await SelectionReader.isStillSelected(target) else {
                fail("La remarque n'est plus sélectionnée : rien n'a été remplacé. Le nouveau texte est copié, collez-le avec ⌘V au bon endroit.", copying: text)
                return
            }
            await PasteInserter.paste(text)
            if !SelectionMatch.isSame(text, target.text), !target.usedCopy,
               let after = SelectionReader.read(from: target.app), SelectionMatch.isSame(after.text, target.text) {
                fail("Ce texte n'a pas pu être remplacé. Le nouveau texte est copié : ouvrez la remarque dans Pronote et collez-le avec ⌘V.", copying: text)
            }
        }
    }

    private func fail(_ message: String, copying text: String) {
        PasteInserter.copy(text)
        rewriter.notice = message
        rewritePanel?.orderFrontRegardless()
    }

    // MARK: Liste de remarques

    @objc func showRemarks() {
        guard let container else { return }
        let panel: NSPanel
        if let existing = remarksPanel {
            panel = existing
        } else {
            panel = Self.window(title: "Mes remarques de bulletin", size: NSSize(width: 760, height: 540))
            panel.contentView = FloatingHostingView(rootView: RemarksView().modelContainer(container))
            panel.delegate = self
            panel.center()
            remarksPanel = panel
        }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    /// Fermée avant de lire ou d'écrire dans l'autre app, pour lui rendre le clavier.
    private func hideRemarks() {
        guard let remarksPanel, remarksPanel.isVisible else { return }
        remarksPanel.orderOut(nil)
        try? container?.mainContext.save()
    }

    // MARK: Fenêtres

    private static func visibleArea(near rect: CGRect) -> CGRect {
        let screen = NSScreen.screens.first { $0.frame.intersects(rect) } ?? NSScreen.main
        return screen?.visibleFrame ?? rect
    }

    private static let spaces: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    /// Élément sans cadre, posé par-dessus les autres apps.
    private static func overlay(size: NSSize) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = spaces
        return panel
    }

    private static func window(title: String, size: NSSize) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .titled, .closable, .resizable], backing: .buffered, defer: false
        )
        panel.title = title
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = spaces
        return panel
    }
}

extension BulletinAssistant: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window === rewritePanel {
            // Les remarques d'élèves ne restent pas en mémoire.
            rewriter.reset(original: "")
            target = nil
        } else if window === remarksPanel {
            try? container?.mainContext.save()
        }
    }
}

/// Répond au premier clic, même quand Calliope n'est pas l'app active.
private final class FloatingHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// La bulle : un clic ouvre le menu, un glissement la déplace.
private final class BubbleView: NSView {
    var onClick: ((NSView) -> Void)?
    var onMoved: ((NSPoint) -> Void)?
    private var grab = NSPoint.zero
    private var start = NSPoint.zero
    private var isDragging = false

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
        NSColor.controlAccentColor.setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.7).setStroke()
        circle.lineWidth = 1.5
        circle.stroke()
        let style = NSImage.SymbolConfiguration(pointSize: 21, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let icon = NSImage(systemSymbolName: "text.bubble.fill", accessibilityDescription: "Calliope")?
            .withSymbolConfiguration(style) else { return }
        icon.draw(in: NSRect(
            x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2,
            width: icon.size.width, height: icon.size.height
        ))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        grab = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        if !isDragging, hypot(mouse.x - start.x, mouse.y - start.y) < 4 { return }
        isDragging = true
        window?.setFrameOrigin(NSPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            if let origin = window?.frame.origin { onMoved?(origin) }
        } else {
            onClick?(self)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Menu Calliope" }
    override func accessibilityPerformPress() -> Bool {
        onClick?(self)
        return true
    }
}

// MARK: - Reformulation

/// Reformulation d'une remarque : texte d'origine, demande éventuelle, proposition.
@MainActor
@Observable
final class RemarkRewriter {
    enum Phase: Equatable {
        case idle, waiting, writing, done
    }

    private(set) var phase: Phase = .idle
    private(set) var original = ""
    var instruction = ""
    /// Modifiable avant de remplacer.
    var proposal = ""
    var notice: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { phase == .waiting || phase == .writing }
    var canGenerate: Bool { !original.isEmpty && !isRunning }
    var canReplace: Bool {
        phase == .done && !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func reset(original: String) {
        task?.cancel()
        task = nil
        phase = .idle
        self.original = original.trimmingCharacters(in: .whitespacesAndNewlines)
        instruction = ""
        proposal = ""
        notice = nil
    }

    func stop() {
        task?.cancel()
        task = nil
        phase = proposal.isEmpty ? .idle : .done
    }

    func run(
        library: TemplateLibrary, remarks: [ReportRemark], provider: any LLMProvider,
        request makeRequest: (PreparedPrompt) -> LLMRequest
    ) {
        guard canGenerate else { return }
        notice = nil
        let request: LLMRequest
        do {
            request = makeRequest(try ReportRemarks.prompt(library: library, text: original, instruction: instruction, remarks: remarks))
        } catch {
            notice = error.localizedDescription
            return
        }
        proposal = ""
        phase = .waiting
        let original = self.original
        task = Task { [weak self] in
            var output = ""
            do {
                for try await event in provider.guardedEventStream(for: request) {
                    guard let self, !Task.isCancelled else { return }
                    guard case let .text(chunk) = event else { continue }
                    output += chunk
                    self.phase = .writing
                    self.proposal = ReportRemarks.clean(output, original: original)
                }
                guard let self, !Task.isCancelled else { return }
                if self.proposal.isEmpty {
                    self.phase = .idle
                    self.notice = "Le modèle n'a rien écrit. Réessayez."
                } else {
                    self.phase = .done
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = self.proposal.isEmpty ? .idle : .done
                self.notice = error.localizedDescription
            }
        }
    }
}
#endif
