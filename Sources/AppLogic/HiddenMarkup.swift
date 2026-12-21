import Foundation

/// Balises de couleur d'un texte : `<span …>` et `</span>`, toujours cachées dans l'éditeur.
public struct ColorTag: Equatable, Sendable {
    public var open: NSRange
    public var close: NSRange

    public init(open: NSRange, close: NSRange) {
        self.open = open
        self.close = close
    }

    /// Du `<` de la balise ouvrante au `>` de la fermante.
    public var span: NSRange { NSUnionRange(open, close) }
    /// Le texte coloré, entre les deux balises.
    public var content: NSRange { NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open)) }
}

/// Curseur et effacement autour des balises cachées : on ne doit ni « buter » sur des
/// caractères invisibles, ni casser une balise en effaçant.
public enum HiddenMarkup {
    public static func tags(in text: String) -> [ColorTag] {
        MarkdownStyle.spans(in: text).compactMap { span in
            guard case .color = span.kind, span.markers.count == 2 else { return nil }
            return ColorTag(open: span.markers[0], close: span.markers[1])
        }
    }

    // MARK: Curseur

    /// Nouvelle position du curseur : il traverse les balises cachées comme si elles n'existaient pas.
    public static func adjustCaret(from old: Int, to new: Int, tags: [ColorTag], length: Int) -> Int {
        guard !tags.isEmpty, new != old else { return new }
        let hidden = HiddenSet(tags)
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

    // MARK: Effacement et saisie

    /// Comment faire une modification de l'utilisateur sans abîmer une balise :
    /// effacer `deletions` (de la fin vers le début), puis insérer le texte tapé à `insertAt`.
    public struct Plan: Equatable, Sendable {
        public var deletions: [NSRange]
        public var insertAt: Int
    }

    /// `nil` : la modification ne touche aucune balise, elle peut se faire telle quelle.
    public static func plan(
        replacing range: NSRange,
        replacementIsEmpty: Bool,
        caret: NSRange,
        tags: [ColorTag],
        length: Int
    ) -> Plan? {
        guard !tags.isEmpty else { return nil }
        let hidden = HiddenSet(tags)

        // Saisie au milieu d'une balise : on la fait juste après.
        if range.length == 0 {
            return hidden.isStrictlyInside(range.location)
                ? Plan(deletions: [], insertAt: hidden.runEnd(from: range.location))
                : nil
        }

        // Tout le texte coloré effacé : la balise part avec lui.
        if replacementIsEmpty, let tag = tags.first(where: { $0.content == range }) {
            return Plan(deletions: [tag.span], insertAt: tag.span.location)
        }

        // Balises touchées dont la paire n'est pas entièrement effacée : on les garde.
        let kept = tags.flatMap { tag -> [NSRange] in
            let span = tag.span
            guard NSIntersectionRange(span, range).length > 0 else { return [] }
            let whollyInside = span.location >= range.location && NSMaxRange(span) <= NSMaxRange(range)
            if whollyInside { return [] }
            return [tag.open, tag.close].filter { NSIntersectionRange($0, range).length > 0 }
        }
        guard !kept.isEmpty else { return nil }
        let pieces = subtract(kept, from: range)
        if !pieces.isEmpty {
            return Plan(deletions: pieces, insertAt: pieces[0].location)
        }
        guard replacementIsEmpty else {
            return Plan(deletions: [], insertAt: hidden.runStart(from: range.location))
        }

        // ⌫ ou ⌦ contre une balise : on efface le caractère visible voisin.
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
        var piece = NSRange(location: position, length: 1)
        // Dernier caractère d'un texte coloré : la balise part avec lui.
        if let tag = tags.first(where: { $0.content == piece }) { piece = tag.span }
        return Plan(deletions: [piece], insertAt: piece.location)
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

    /// Positions cachées (caractères des balises).
    private struct HiddenSet {
        let ranges: [NSRange]

        init(_ tags: [ColorTag]) {
            ranges = tags.flatMap { [$0.open, $0.close] }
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
