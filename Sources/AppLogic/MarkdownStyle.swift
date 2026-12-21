import Foundation

/// Repère la mise en forme Markdown d'un texte, pour l'afficher sans ses caractères de balisage.
///
/// Le texte reste du Markdown : l'éditeur cache seulement les « marqueurs » (`##`, `**`, `[…](…)`…)
/// des lignes où le curseur n'est pas. Toutes les positions sont en UTF-16 (`NSRange`),
/// comme dans `NSTextView`.
public struct MarkdownSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case quote
        /// Puce de liste : `range` est le seul caractère `-`, `*` ou `+`, affiché comme « • ».
        case bullet
        case rule
        case bold
        case italic
        case strikethrough
        /// Texte coloré : les balises `<span style="…">` et `</span>` sont toujours cachées.
        case color(ColorStyle)
        case code
        case link
    }

    public var kind: Kind
    /// Le texte mis en forme, sans les marqueurs.
    public var content: NSRange
    /// Les caractères de balisage, cachés hors de la ligne en cours.
    public var markers: [NSRange]
    /// Marqueurs cachés même sur la ligne du curseur (balises de couleur).
    public var alwaysHidden: Bool

    public init(kind: Kind, content: NSRange, markers: [NSRange] = [], alwaysHidden: Bool = false) {
        self.kind = kind
        self.content = content
        self.markers = markers
        self.alwaysHidden = alwaysHidden
    }
}

public enum MarkdownStyle {
    /// Toutes les mises en forme reconnues, ligne par ligne (aucune ne traverse une fin de ligne).
    public static func spans(in text: String) -> [MarkdownSpan] {
        let ns = text as NSString
        var spans: [MarkdownSpan] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            spans += lineSpans(ns, line: line)
        }
        return spans
    }

    /// Les lignes (paragraphes) touchées par la sélection : leurs marqueurs restent visibles.
    public static func activeLines(in text: String, selection: NSRange) -> NSRange {
        let ns = text as NSString
        guard selection.location <= ns.length else { return NSRange(location: ns.length, length: 0) }
        let clamped = NSRange(location: selection.location, length: min(selection.length, ns.length - selection.location))
        return ns.paragraphRange(for: clamped)
    }

    /// Les marqueurs à cacher : ceux qui ne sont pas sur une ligne active, et les balises de couleur.
    public static func hiddenMarkers(_ spans: [MarkdownSpan], activeLines: NSRange) -> [NSRange] {
        spans.flatMap { span in
            span.markers.filter { marker in
                span.alwaysHidden || !(activeLines.length > 0 && NSLocationInRange(marker.location, activeLines))
            }
        }
    }

    // MARK: Analyse d'une ligne

    private static func lineSpans(_ ns: NSString, line: NSRange) -> [MarkdownSpan] {
        var spans: [MarkdownSpan] = []
        var inline = line // partie de la ligne où chercher gras, italique, liens…

        if let match = first(Pattern.rule, in: ns, range: line) {
            return [MarkdownSpan(kind: .rule, content: match.range)]
        } else if let match = first(Pattern.heading, in: ns, range: line) {
            let marker = match.range
            let level = match.range(at: 1).length
            let content = NSRange(location: NSMaxRange(marker), length: NSMaxRange(line) - NSMaxRange(marker))
            spans.append(MarkdownSpan(kind: .heading(level: level), content: content, markers: [marker]))
            inline = content
        } else if let match = first(Pattern.quote, in: ns, range: line) {
            let marker = match.range
            let content = NSRange(location: NSMaxRange(marker), length: NSMaxRange(line) - NSMaxRange(marker))
            spans.append(MarkdownSpan(kind: .quote, content: content, markers: [marker]))
            inline = content
        } else if let match = first(Pattern.bullet, in: ns, range: line) {
            spans.append(MarkdownSpan(kind: .bullet, content: match.range(at: 1)))
            inline = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(line) - NSMaxRange(match.range))
        }

        // Le code passe en premier : rien n'est interprété à l'intérieur.
        var taken: [NSRange] = []
        func add(_ kind: MarkdownSpan.Kind, _ pattern: NSRegularExpression, open: Int, close: Int) {
            pattern.enumerateMatches(in: ns as String, range: inline) { match, _, _ in
                guard let whole = match?.range, !taken.contains(where: { NSIntersectionRange($0, whole).length > 0 }) else { return }
                let content = NSRange(location: whole.location + open, length: whole.length - open - close)
                let markers = [NSRange(location: whole.location, length: open),
                               NSRange(location: NSMaxRange(whole) - close, length: close)]
                spans.append(MarkdownSpan(kind: kind, content: content, markers: markers))
                if kind == .code { taken.append(whole) }
            }
        }
        add(.code, Pattern.code, open: 1, close: 1)

        // Couleurs (après le code : une balise dans du code reste du texte).
        ColorMarkup.spanPattern.enumerateMatches(in: ns as String, range: inline) { match, _, _ in
            guard let match, !taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            let content = match.range(at: 2)
            let opening = NSRange(location: match.range.location, length: content.location - match.range.location)
            let closing = NSRange(location: NSMaxRange(content), length: NSMaxRange(match.range) - NSMaxRange(content))
            let style = ColorStyle(css: ns.substring(with: match.range(at: 1)))
            spans.append(MarkdownSpan(kind: .color(style), content: content, markers: [opening, closing], alwaysHidden: true))
        }
        add(.strikethrough, Pattern.strikethrough, open: 2, close: 2)
        add(.bold, Pattern.boldStars, open: 2, close: 2)
        add(.bold, Pattern.boldUnderscores, open: 2, close: 2)
        add(.italic, Pattern.italicStar, open: 1, close: 1)
        add(.italic, Pattern.italicUnderscore, open: 1, close: 1)

        Pattern.link.enumerateMatches(in: ns as String, range: inline) { match, _, _ in
            guard let match, !taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            let label = match.range(at: 1)
            let opening = NSRange(location: match.range.location, length: 1) // [
            let closing = NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label)) // ](url)
            spans.append(MarkdownSpan(kind: .link, content: label, markers: [opening, closing]))
        }
        return spans
    }

    private static func first(_ pattern: NSRegularExpression, in ns: NSString, range: NSRange) -> NSTextCheckingResult? {
        pattern.firstMatch(in: ns as String, range: range)
    }

    private enum Pattern {
        nonisolated(unsafe) static let heading = regex(#"^(#{1,6})[ \t]+"#)
        nonisolated(unsafe) static let quote = regex(#"^>[ \t]?"#)
        nonisolated(unsafe) static let bullet = regex(#"^[ \t]*([-*+])[ \t]+"#)
        nonisolated(unsafe) static let rule = regex(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)
        nonisolated(unsafe) static let code = regex(#"`[^`\n]+`"#)
        nonisolated(unsafe) static let boldStars = regex(#"\*\*(?=\S)[^\n]+?(?<=\S)\*\*"#)
        nonisolated(unsafe) static let boldUnderscores = regex(#"(?<!\w)__(?=\S)[^\n]+?(?<=\S)__(?!\w)"#)
        nonisolated(unsafe) static let italicStar = regex(#"(?<![*\w])\*(?=[^\s*])[^*\n]*?(?<=[^\s*])\*(?![*\w])"#)
        nonisolated(unsafe) static let italicUnderscore = regex(#"(?<![_\w])_(?=[^\s_])[^_\n]*?(?<=[^\s_])_(?![_\w])"#)
        nonisolated(unsafe) static let strikethrough = regex(#"~~(?=\S)[^\n]+?(?<=\S)~~"#)
        nonisolated(unsafe) static let link = regex(#"\[([^\]\n]+)\]\([^)\s]+\)"#)

        private static func regex(_ pattern: String) -> NSRegularExpression {
            // Motifs fixes, vérifiés par les tests.
            try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        }
    }
}
