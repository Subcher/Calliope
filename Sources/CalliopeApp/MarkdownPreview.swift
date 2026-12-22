#if os(macOS)
import AppKit
import SwiftUI

/// Texte Markdown en lecture seule, avec la même mise en forme que l'éditeur (réponses de l'IA).
struct MarkdownPreview: NSViewRepresentable {
    let text: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layoutManager = CalliopeLayoutManager()
        layoutManager.delegate = HiddenGlyphs.shared
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 10)
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.documentView = textView
        context.coordinator.observe(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        MarkdownHighlighter.apply(to: textView)
    }

    /// Les tableaux dépendent de la largeur : on refait la mise en forme quand elle change.
    final class Coordinator: NSObject {
        private var lastWidth: CGFloat = 0

        func observe(_ textView: NSTextView) {
            textView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(resized(_:)),
                name: NSView.frameDidChangeNotification, object: textView
            )
        }

        @MainActor @objc private func resized(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, abs(textView.frame.width - lastWidth) > 1 else { return }
            lastWidth = textView.frame.width
            DispatchQueue.main.async { [weak textView] in
                if let textView { MarkdownHighlighter.apply(to: textView) }
            }
        }
    }
}
#endif
