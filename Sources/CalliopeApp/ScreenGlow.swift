#if os(macOS)
import AppKit
import SwiftUI

/// Bordure verte lumineuse autour de chaque écran pendant que la dictée écoute.
///
/// Une fenêtre transparente par écran, au-dessus de tout (barre des menus et apps en plein
/// écran comprises), qui laisse passer les clics et ne prend jamais le focus.
/// La lueur s'intensifie un peu avec la voix.
@MainActor
final class ScreenGlow {
    private unowned let controller: DictationController
    private var windows: [NSWindow] = []
    private var isVisible = false

    init(controller: DictationController) {
        self.controller = controller
    }

    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        if visible { show() } else { hide() }
    }

    private func show() {
        // Recréées à chaque fois : les écrans branchés ont pu changer.
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map(makeWindow)
        for window in windows {
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        let shown = windows
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            shown.forEach { $0.animator().alphaValue = 1 }
        }
    }

    private func hide() {
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            closing.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            MainActor.assumeIsolated {
                closing.forEach { $0.orderOut(nil) }
            }
        }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: ScreenGlowView(controller: controller))
        hosting.sizingOptions = [] // la fenêtre garde la taille de l'écran
        window.contentView = hosting
        return window
    }
}

struct ScreenGlowView: View {
    let controller: DictationController

    private static let green = Color(red: 0.20, green: 0.90, blue: 0.40)
    private static let corner: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        ZStack {
            // Lueur : couches floues fixes, dont seule l'opacité varie (peu coûteux).
            ZStack {
                shape.strokeBorder(Self.green.opacity(0.55), lineWidth: 22).blur(radius: 18)
                shape.strokeBorder(Self.green.opacity(0.8), lineWidth: 8).blur(radius: 5)
            }
            .opacity(0.55 + 0.45 * Double(controller.level))
            .animation(.easeOut(duration: 0.15), value: controller.level)

            // Trait fin et net.
            shape.strokeBorder(Self.green, lineWidth: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
#endif
