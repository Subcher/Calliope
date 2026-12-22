import Foundation

/// Repère la mise en forme Markdown d'un texte, pour l'afficher sans ses caractères de balisage.
///
/// Le texte reste du Markdown : l'éditeur cache seulement les « marqueurs » (`##`, `**`, `[…](…)`…).
/// Toutes les positions sont en UTF-16 (`NSRange`), comme dans `NSTextView`.
public struct MarkdownSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case quote
        /// Puce de liste : `range` est le seul caractère `-`, `*` ou `+`, affiché comme « • ».
        case bullet
        /// Tâche `- [ ] …` ou `- [x] …` : le marqueur est `- [ ] `, dessiné en case à cocher.
        case todo(checked: Bool)
        /// Ligne d'un encadré (`> [!note] …` puis `> …`).
        case callout(CalloutKind)
        case rule
        case bold
        case italic
        case strikethrough
        /// Texte coloré : balises `<span style="…">` et `</span>`.
        case color(ColorStyle)
        case code
        case link
    }

    public var kind: Kind
    /// Le texte mis en forme, sans les marqueurs.
    public var content: NSRange
    /// Les caractères de balisage, cachés dans l'éditeur.
    public var markers: [NSRange]

    public init(kind: Kind, content: NSRange, markers: [NSRange] = []) {
        self.kind = kind
        self.content = content
        self.markers = markers
    }
}

public enum MarkdownStyle {
    /// Toutes les mises en forme reconnues, ligne par ligne (aucune ne traverse une fin de ligne).
    public static func spans(in text: String) -> [MarkdownSpan] {
        let ns = text as NSString
        let blocks = blocks(in: text)
        var spans: [MarkdownSpan] = []
        for line in ns.allLines() where line.length > 0 {
            let block = blocks.first { line.location >= $0.range.location && NSMaxRange(line) <= NSMaxRange($0.range) }
            switch block?.kind {
            case .table, .image:
                continue // dessinés à part
            case let .callout(kind):
                spans += calloutLineSpans(ns, line: line, kind: kind)
            default:
                spans += lineSpans(ns, line: line)
            }
        }
        return spans
    }

    /// Les marqueurs à cacher : tous.
    public static func hiddenMarkers(_ spans: [MarkdownSpan]) -> [NSRange] {
        spans.flatMap(\.markers)
    }

    /// Titres, citations et encadrés encore vides : le dernier caractère du marqueur garde un glyphe
    /// (invisible), sinon la ligne n'a rien à mettre en page et s'écrase.
    public static func emptyLineAnchors(_ spans: [MarkdownSpan]) -> [NSRange] {
        spans.compactMap { span in
            switch span.kind {
            case .heading, .quote, .callout: break
            default: return nil
            }
            guard span.content.length == 0, let marker = span.markers.first, marker.length > 0 else { return nil }
            return NSRange(location: NSMaxRange(marker) - 1, length: 1)
        }
    }

    /// Les citations, lignes voisines réunies (une seule barre verticale), sans la fin de ligne finale.
    public static func quoteGroups(_ spans: [MarkdownSpan]) -> [NSRange] {
        var groups: [NSRange] = []
        for span in spans where span.kind == .quote {
            guard let marker = span.markers.first else { continue }
            let line = NSUnionRange(marker, span.content)
            if let last = groups.last, line.location <= NSMaxRange(last) + 1 {
                groups[groups.count - 1] = NSUnionRange(last, line)
            } else {
                groups.append(line)
            }
        }
        return groups
    }

    // MARK: Analyse d'une ligne

    private static func calloutLineSpans(_ ns: NSString, line: NSRange, kind: CalloutKind) -> [MarkdownSpan] {
        let match = BlockPattern.calloutHeader.firstMatch(in: ns as String, range: line)
            ?? BlockPattern.quoteLine.firstMatch(in: ns as String, range: line)
        guard let marker = match?.range else { return inlineSpans(ns, inline: line) }
        let content = NSRange(location: NSMaxRange(marker), length: NSMaxRange(line) - NSMaxRange(marker))
        return [MarkdownSpan(kind: .callout(kind), content: content, markers: [marker])] + inlineSpans(ns, inline: content)
    }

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
        } else if let match = TaskList.pattern.firstMatch(in: ns as String, range: line) {
            let marker = NSRange(location: match.range(at: 2).location, length: NSMaxRange(match.range) - match.range(at: 2).location)
            let content = NSRange(location: NSMaxRange(marker), length: NSMaxRange(line) - NSMaxRange(marker))
            let checked = ns.substring(with: match.range(at: 3)) != " "
            spans.append(MarkdownSpan(kind: .todo(checked: checked), content: content, markers: [marker]))
            inline = content
        } else if let match = first(Pattern.bullet, in: ns, range: line) {
            spans.append(MarkdownSpan(kind: .bullet, content: match.range(at: 1)))
            inline = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(line) - NSMaxRange(match.range))
        }
        return spans + inlineSpans(ns, inline: inline)
    }

    /// Gras, italique, barré, code, couleurs et liens d'une partie de ligne.
    private static func inlineSpans(_ ns: NSString, inline: NSRange) -> [MarkdownSpan] {
        var spans: [MarkdownSpan] = []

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
        var excluded = taken // où `*` et `_` ne comptent pas (code, balises, adresses des liens)
        ColorMarkup.spanPattern.enumerateMatches(in: ns as String, range: inline) { match, _, _ in
            guard let match, !taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            let content = match.range(at: 2)
            let opening = NSRange(location: match.range.location, length: content.location - match.range.location)
            let closing = NSRange(location: NSMaxRange(content), length: NSMaxRange(match.range) - NSMaxRange(content))
            let style = ColorStyle(css: ns.substring(with: match.range(at: 1)))
            spans.append(MarkdownSpan(kind: .color(style), content: content, markers: [opening, closing]))
            excluded += [opening, closing]
        }
        add(.strikethrough, Pattern.strikethrough, open: 2, close: 2)

        var links: [MarkdownSpan] = []
        Pattern.link.enumerateMatches(in: ns as String, range: inline) { match, _, _ in
            guard let match, !taken.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return }
            let label = match.range(at: 1)
            let opening = NSRange(location: match.range.location, length: 1) // [
            let closing = NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label)) // ](url)
            links.append(MarkdownSpan(kind: .link, content: label, markers: [opening, closing]))
            excluded += [opening, closing]
        }

        spans += Emphasis.spans(in: ns, range: inline, excluded: excluded)
        spans += links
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
        nonisolated(unsafe) static let strikethrough = regex(#"~~(?=\S)[^\n]+?(?<=\S)~~"#)
        nonisolated(unsafe) static let link = regex(#"\[([^\]\n]+)\]\([^)\s]+\)"#)

        private static func regex(_ pattern: String) -> NSRegularExpression {
            // Motifs fixes, vérifiés par les tests.
            try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        }
    }
}
