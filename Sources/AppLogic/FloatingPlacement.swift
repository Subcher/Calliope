#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Position des petites fenêtres flottantes (origine en bas à gauche, comme AppKit).
public enum FloatingPlacement {
    /// Centré au-dessus de la sélection ; en dessous s'il n'y a pas la place.
    public static func above(_ selection: CGRect, size: CGSize, in screen: CGRect, gap: CGFloat = 8) -> CGPoint {
        var origin = CGPoint(x: selection.midX - size.width / 2, y: selection.maxY + gap)
        if origin.y + size.height > screen.maxY { origin.y = selection.minY - gap - size.height }
        return clamped(origin, size: size, in: screen)
    }

    /// Sous la sélection, pour la laisser visible ; au-dessus s'il n'y a pas la place.
    public static func below(_ selection: CGRect, size: CGSize, in screen: CGRect, gap: CGFloat = 12) -> CGPoint {
        var origin = CGPoint(x: selection.midX - size.width / 2, y: selection.minY - gap - size.height)
        if origin.y < screen.minY { origin.y = selection.maxY + gap }
        return clamped(origin, size: size, in: screen)
    }

    /// Ramène la fenêtre entièrement dans l'écran.
    public static func clamped(_ origin: CGPoint, size: CGSize, in screen: CGRect) -> CGPoint {
        CGPoint(
            x: max(screen.minX, min(origin.x, screen.maxX - size.width)),
            y: max(screen.minY, min(origin.y, screen.maxY - size.height))
        )
    }

    /// Rectangle d'Accessibilité (origine en haut à gauche de l'écran principal) vers AppKit.
    public static func fromAccessibility(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Vérifie que l'on va bien remplacer le texte d'origine, et pas la remarque d'un autre élève.
public enum SelectionMatch {
    /// Même texte, sans tenir compte des espaces et des retours à la ligne.
    public static func isSame(_ a: String, _ b: String) -> Bool {
        let first = words(a)
        return !first.isEmpty && first == words(b)
    }

    private static func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }
}
