#if os(macOS)
import AppKit
import ApplicationServices
import AppLogic

/// Texte sélectionné dans une autre app.
struct CapturedSelection {
    var text: String
    var app: NSRunningApplication
    /// Position à l'écran (coordonnées AppKit), si l'app la donne.
    var bounds: CGRect?
    /// Champ et passage sélectionné, pour pouvoir refaire la sélection.
    var element: AXUIElement?
    var range: CFRange?
    /// Lu avec ⌘C, faute de mieux : on vérifiera de la même façon.
    var usedCopy = false
}

/// Lit la sélection des autres apps (autorisation « Accessibilité » nécessaire).
@MainActor
enum SelectionReader {
    /// Lecture par l'accessibilité, sans rien modifier.
    static func read(from app: NSRunningApplication) -> CapturedSelection? {
        guard PasteInserter.isTrusted else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Une app bloquée ne doit pas bloquer Calliope.
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let focused = element(root, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.5)
        // Jamais les mots de passe.
        if string(focused, kAXSubroleAttribute) == kAXSecureTextFieldSubrole { return nil }
        return readField(focused, app: app) ?? readWebPage(focused, app: app)
    }

    /// Champ de texte où se trouve le curseur : son contenu et le passage sélectionné.
    static func focusedField(in app: NSRunningApplication) -> (text: String, selected: String)? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let field = element(root, kAXFocusedUIElementAttribute),
              let role = string(field, kAXRoleAttribute), [kAXTextAreaRole, kAXTextFieldRole].contains(role),
              string(field, kAXSubroleAttribute) != kAXSecureTextFieldSubrole
        else { return nil }
        return (string(field, kAXValueAttribute) ?? "", string(field, kAXSelectedTextAttribute) ?? "")
    }

    /// Accessibilité, sinon ⌘C (le presse-papiers est remis comme avant).
    static func readOrCopy(from app: NSRunningApplication) async -> CapturedSelection? {
        if let selection = read(from: app) { return selection }
        guard PasteInserter.isTrusted, let text = await PasteInserter.copySelection(), !isBlank(text) else { return nil }
        return CapturedSelection(text: text, app: app, usedCopy: true)
    }

    /// Le même texte est-il encore sélectionné ? Sinon, on essaie de refaire la sélection.
    static func isStillSelected(_ selection: CapturedSelection) async -> Bool {
        if await matches(selection) { return true }
        guard let field = selection.element, var range = selection.range,
              let value = AXValueCreate(.cfRange, &range)
        else { return false }
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value)
        try? await Task.sleep(for: .milliseconds(150))
        return await matches(selection)
    }

    private static func matches(_ selection: CapturedSelection) async -> Bool {
        let current: String?
        if selection.usedCopy {
            current = await PasteInserter.copySelection()
        } else {
            current = read(from: selection.app)?.text
        }
        return current.map { SelectionMatch.isSame($0, selection.text) } ?? false
    }

    // MARK: Champ de texte

    private static func readField(_ field: AXUIElement, app: NSRunningApplication) -> CapturedSelection? {
        guard let text = string(field, kAXSelectedTextAttribute), !isBlank(text) else { return nil }
        var selection = CapturedSelection(text: text, app: app, element: field)
        if let selected = value(field, kAXSelectedTextRangeAttribute), CFGetTypeID(selected) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(selected as! AXValue, .cfRange, &range) { selection.range = range }
            selection.bounds = rect(parameterized(field, kAXBoundsForRangeParameterizedAttribute, selected))
        }
        return selection
    }

    // MARK: Page web (WebKit)

    /// Texte sélectionné hors d'un champ ordinaire, par exemple dans une zone modifiable de la page.
    private static func readWebPage(_ focused: AXUIElement, app: NSRunningApplication) -> CapturedSelection? {
        var current: AXUIElement? = focused
        for _ in 0..<30 {
            guard let node = current else { return nil }
            if let marker = value(node, "AXSelectedTextMarkerRange"),
               let text = parameterized(node, "AXStringForTextMarkerRange", marker) as? String, !isBlank(text) {
                return CapturedSelection(
                    text: text, app: app,
                    bounds: rect(parameterized(node, "AXBoundsForTextMarkerRange", marker))
                )
            }
            current = element(node, kAXParentAttribute)
        }
        return nil
    }

    // MARK: Accès aux attributs

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private static func parameterized(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &result) == .success else { return nil }
        return result
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    private static func rect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.height > 0,
              let primary = NSScreen.screens.first
        else { return nil }
        return FloatingPlacement.fromAccessibility(rect, primaryScreenHeight: primary.frame.height)
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Signale quand l'utilisateur vient de sélectionner du texte dans Safari.
///
/// Seulement Safari : ailleurs, un bouton à chaque sélection gênerait (la bulle reste disponible).
@MainActor
final class SelectionWatcher {
    var onSelection: ((CapturedSelection) -> Void)?
    /// La sélection a sans doute changé : le bouton doit disparaître.
    var onDismiss: (() -> Void)?

    private var monitor: Any?
    private var pending: Task<Void, Never>?
    private var mouseDown = NSPoint.zero

    /// À relancer quand l'autorisation Accessibilité vient d'être donnée.
    func start() {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .scrollWheel, .keyDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        cancel()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            mouseDown = NSEvent.mouseLocation
            dismiss()
        case .leftMouseUp:
            // Glisser, double-clic ou ⇧ clic : un simple clic ne sélectionne rien.
            let end = NSEvent.mouseLocation
            let moved = hypot(end.x - mouseDown.x, end.y - mouseDown.y) > 3
            if moved || event.clickCount > 1 || event.modifierFlags.contains(.shift) { schedule() }
        case .scrollWheel:
            dismiss()
        case .keyDown:
            dismiss()
            let arrows: ClosedRange<UInt16> = 123...126
            let extends = event.modifierFlags.contains(.shift) && arrows.contains(event.keyCode)
            let selectsAll = event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "a"
            if extends || selectsAll { schedule() }
        default:
            break
        }
    }

    private func dismiss() {
        cancel()
        onDismiss?()
    }

    private func schedule() {
        cancel()
        guard let app = NSWorkspace.shared.frontmostApplication, Self.isSafari(app) else { return }
        pending = Task { [weak self] in
            // Laisse à Safari le temps de mettre la sélection à jour.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, app.isActive, let selection = SelectionReader.read(from: app) else { return }
            self.onSelection?(selection)
        }
    }

    /// Safari, et les sites ajoutés au Dock depuis Safari.
    static func isSafari(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier?.hasPrefix("com.apple.Safari") ?? false
    }
}
#endif
