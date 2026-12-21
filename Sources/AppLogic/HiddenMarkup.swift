import Foundation

/// Marqueurs Markdown cachés dans l'éditeur.
///
/// - en paire autour d'un texte : `**…**`, `*…*`, `~~…~~`, `` `…` ``, `[…](url)`, `<span …>…</span>` ;
/// - en début de ligne (`close == nil`) : `## ` d'un titre, `> ` d'une citation.
public struct HiddenTag: Equatable, Sendable {
    public var open: NSRange
    public var close: NSRange?
    /// Le texte mis en forme, sans les marqueurs.
    public var content: NSRange

    public init(open: NSRange, close: NSRange? = nil, content: NSRange) {
        self.open = open
        self.close = close
        self.content = content
    }

    /// Marqueur de début de ligne (titre, citation).
    public var isPrefix: Bool { close == nil }
    /// Les caractères cachés.
    public var markers: [NSRange] { [open] + (close.map { [$0] } ?? []) }
    /// Du premier au dernier caractère caché (le marqueur seul pour un début de ligne).
    public var span: NSRange { close.map { NSUnionRange(open, $0) } ?? open }
}

/// Curseur et effacement autour des marqueurs cachés : on ne doit ni « buter » sur des
/// caractères invisibles, ni casser un marqueur en effaçant.
public enum HiddenMarkup {
    public static func tags(in text: String) -> [HiddenTag] {
        MarkdownStyle.spans(in: text).compactMap { span in
            switch span.markers.count {
            case 1: return HiddenTag(open: span.markers[0], content: span.content)
            case 2: return HiddenTag(open: span.markers[0], close: span.markers[1], content: span.content)
            default: return nil
            }
        }
    }

    // MARK: Curseur

    /// Nouvelle position du curseur : il traverse les marqueurs cachés comme s'ils n'existaient pas.
    public static func adjustCaret(from old: Int, to new: Int, tags: [HiddenTag], length: Int) -> Int {
        guard !tags.isEmpty, new != old else { return new }
        return afterPrefix(moved(from: old, to: new, hidden: HiddenSet(tags), length: length), tags: tags)
    }

    private static func moved(from old: Int, to new: Int, hidden: HiddenSet, length: Int) -> Int {
        if new > old {
            if (old..<new).allSatisfy(hidden.contains) {
                // Seuls des caractères cachés ont été franchis : on avance jusqu'au prochain visible.
                var position = new
                while position < length, hidden.contains(position) { position += 1 }
                return position < length ? position + 1 : position
            }
            if hidden.isStrictlyInside(new) { return hidden.runEnd(from: new) }
        } else {
            if (new..<old).allSatisfy(hidden.contains) {
                var position = new
                while position > 0, hidden.contains(position - 1) { position -= 1 }
                return position > 0 ? position - 1 : position
            }
            if hidden.isStrictlyInside(new) { return hidden.runStart(from: new) }
        }
        return new
    }

    /// Le début d'une ligne de titre ou de citation, avant son `## ` caché, devient le début du texte.
    private static func afterPrefix(_ position: Int, tags: [HiddenTag]) -> Int {
        tags.first { $0.isPrefix && $0.open.location == position }.map { NSMaxRange($0.open) } ?? position
    }

    // MARK: Effacement et saisie

    /// Comment faire une modification de l'utilisateur sans abîmer un marqueur :
    /// effacer `deletions` (de la fin vers le début), puis insérer le texte tapé à `insertAt`.
    public struct Plan: Equatable, Sendable {
        public var deletions: [NSRange]
        public var insertAt: Int
    }

    /// `nil` : la modification ne touche aucun marqueur, elle peut se faire telle quelle.
    public static func plan(
        replacing range: NSRange,
        with replacement: String,
        caret: NSRange,
        tags: [HiddenTag],
        length: Int
    ) -> Plan? {
        guard !tags.isEmpty else { return nil }
        let hidden = HiddenSet(tags)
        let prefixes = tags.filter(\.isPrefix)

        // Saisie.
        if range.length == 0 {
            let location = range.location
            if replacement == "\n", let prefix = prefixes.first(where: { NSMaxRange($0.open) == location }) {
                // Retour au début d'un titre : une ligne vide au-dessus, le titre reste un titre.
                return Plan(deletions: [], insertAt: prefix.open.location)
            }
            if replacement != "\n", let prefix = prefixes.first(where: { $0.open.location == location }) {
                // Avant le `## ` caché : on écrit dans le titre.
                return Plan(deletions: [], insertAt: NSMaxRange(prefix.open))
            }
            // Au milieu d'un marqueur : juste après.
            return hidden.isStrictlyInside(location) ? Plan(deletions: [], insertAt: hidden.runEnd(from: location)) : nil
        }

        if replacement.isEmpty {
            // Tout le texte mis en forme effacé : ses marqueurs partent avec lui.
            if let span = enclosingSpan(of: range, tags: tags) {
                return Plan(deletions: [span], insertAt: span.location)
            }
            // ⌫ au début d'un titre ou d'une citation : il redevient du texte.
            if caret.length == 0, caret.location == NSMaxRange(range),
               let prefix = prefixes.first(where: { NSMaxRange($0.open) == caret.location }) {
                return Plan(deletions: [prefix.open], insertAt: prefix.open.location)
            }
            // Fin de ligne effacée devant un titre : son texte rejoint la ligne d'avant, sans le `## `.
            if let prefix = prefixes.first(where: { $0.open.location == NSMaxRange(range) }) {
                return Plan(deletions: [range, prefix.open], insertAt: range.location)
            }
        }

        // Marqueurs touchés dont l'ensemble n'est pas entièrement effacé : on les garde.
        let kept = tags.flatMap { tag -> [NSRange] in
            let span = tag.span
            guard NSIntersectionRange(span, range).length > 0 else { return [] }
            let whollyInside = span.location >= range.location && NSMaxRange(span) <= NSMaxRange(range)
            if whollyInside { return [] }
            return tag.markers.filter { NSIntersectionRange($0, range).length > 0 }
        }
        guard !kept.isEmpty else { return nil }
        let pieces = subtract(kept, from: range)
        if !pieces.isEmpty {
            return Plan(deletions: pieces, insertAt: pieces[0].location)
        }
        guard replacement.isEmpty else {
            return Plan(deletions: [], insertAt: hidden.runStart(from: range.location))
        }

        // ⌫ ou ⌦ contre un marqueur : on efface le caractère visible voisin.
        let backward = caret.length == 0 && NSMaxRange(range) == caret.location
        var position: Int
        if backward {
            position = range.location
            while position >= 0, hidden.contains(position) { position -= 1 }
        } else {
            position = NSMaxRange(range)
            while position < length, hidden.contains(position) { position += 1 }
        }
        guard position >= 0, position < length else {
            return Plan(deletions: [], insertAt: caret.location)
        }
        // Dernier caractère d'un texte mis en forme : ses marqueurs partent avec lui.
        let piece = enclosingSpan(of: NSRange(location: position, length: 1), tags: tags) ?? NSRange(location: position, length: 1)
        return Plan(deletions: [piece], insertAt: piece.location)
    }

    /// Si `range` est tout le texte d'une mise en forme en paire, cette mise en forme entière,
    /// et ainsi de suite vers l'extérieur (`<span>**mot**</span>`).
    private static func enclosingSpan(of range: NSRange, tags: [HiddenTag]) -> NSRange? {
        var current = range
        var found = false
        while let tag = tags.first(where: { !$0.isPrefix && $0.content == current }) {
            current = tag.span
            found = true
        }
        return found ? current : nil
    }

    private static func subtract(_ removed: [NSRange], from range: NSRange) -> [NSRange] {
        var pieces: [NSRange] = []
        var cursor = range.location
        for cut in removed.sorted(by: { $0.location < $1.location }) {
            let start = max(cut.location, range.location)
            if start > cursor { pieces.append(NSRange(location: cursor, length: start - cursor)) }
            cursor = max(cursor, min(NSMaxRange(cut), NSMaxRange(range)))
        }
        if cursor < NSMaxRange(range) { pieces.append(NSRange(location: cursor, length: NSMaxRange(range) - cursor)) }
        return pieces
    }

    /// Positions cachées (caractères des marqueurs).
    private struct HiddenSet {
        let ranges: [NSRange]

        init(_ tags: [HiddenTag]) {
            ranges = tags.flatMap(\.markers)
        }

        func contains(_ index: Int) -> Bool {
            ranges.contains { NSLocationInRange(index, $0) }
        }

        /// Une position entre deux caractères cachés (donc invisible à l'écran).
        func isStrictlyInside(_ position: Int) -> Bool {
            position > 0 && contains(position - 1) && contains(position)
        }

        func runStart(from position: Int) -> Int {
            var start = position
            while start > 0, contains(start - 1) { start -= 1 }
            return start
        }

        func runEnd(from position: Int) -> Int {
            var end = position
            while contains(end) { end += 1 }
            return end
        }
    }
}
