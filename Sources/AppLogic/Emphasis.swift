import Foundation

/// Gras et italique selon la règle de CommonMark : des suites de `*` ou de `_` qui s'ouvrent
/// et se ferment, deux caractères pour le gras, un pour l'italique.
///
/// Gère les cas que des expressions régulières ratent : `***gras et italique***`,
/// `**gras *et italique***`, `*italique **et gras***`…
enum Emphasis {
    private struct Delimiter {
        let character: UInt16
        /// Caractères pas encore utilisés : `start ..< end`.
        var start: Int
        var end: Int
        let originalCount: Int
        let canOpen: Bool
        let canClose: Bool
        var active = true

        var count: Int { end - start }
    }

    private static let star: UInt16 = 42 // *
    private static let underscore: UInt16 = 95 // _

    static func spans(in ns: NSString, range: NSRange, excluded: [NSRange]) -> [MarkdownSpan] {
        var delimiters = runs(in: ns, range: range, excluded: excluded)
        var bold: [MarkdownSpan] = []
        var italic: [MarkdownSpan] = []

        var closerIndex = 0
        while closerIndex < delimiters.count {
            guard delimiters[closerIndex].canClose, delimiters[closerIndex].count > 0 else {
                closerIndex += 1
                continue
            }
            // L'ouvrant le plus proche du même caractère.
            var openerIndex: Int?
            var index = closerIndex - 1
            while index >= 0 {
                let opener = delimiters[index]
                let closer = delimiters[closerIndex]
                if opener.active, opener.canOpen, opener.count > 0, opener.character == closer.character,
                   !breaksRuleOfThree(opener, closer) {
                    openerIndex = index
                    break
                }
                index -= 1
            }
            guard let openerIndex else {
                // Rien à fermer : s'il ne peut pas ouvrir non plus, il ne sert plus à rien.
                if !delimiters[closerIndex].canOpen { delimiters[closerIndex].active = false }
                closerIndex += 1
                continue
            }

            let used = delimiters[openerIndex].count >= 2 && delimiters[closerIndex].count >= 2 ? 2 : 1
            let openMarker = NSRange(location: delimiters[openerIndex].end - used, length: used)
            let closeMarker = NSRange(location: delimiters[closerIndex].start, length: used)
            delimiters[openerIndex].end -= used
            delimiters[closerIndex].start += used
            let content = NSRange(location: NSMaxRange(openMarker), length: closeMarker.location - NSMaxRange(openMarker))
            let span = MarkdownSpan(kind: used == 2 ? .bold : .italic, content: content, markers: [openMarker, closeMarker])
            if used == 2 { bold.append(span) } else { italic.append(span) }

            // Les délimiteurs entre les deux ne peuvent plus servir.
            for between in (openerIndex + 1)..<closerIndex { delimiters[between].active = false }
            // Le fermant a peut-être encore des caractères (`***`) : on recommence avec lui.
        }
        let byLocation: (MarkdownSpan, MarkdownSpan) -> Bool = { $0.content.location < $1.content.location }
        return bold.sorted(by: byLocation) + italic.sorted(by: byLocation)
    }

    /// CommonMark : `*a**b*` ne se ferme pas n'importe comment (règle « multiple de 3 »).
    private static func breaksRuleOfThree(_ opener: Delimiter, _ closer: Delimiter) -> Bool {
        guard opener.canClose || closer.canOpen else { return false }
        let sum = opener.originalCount + closer.originalCount
        return sum % 3 == 0 && !(opener.originalCount % 3 == 0 && closer.originalCount % 3 == 0)
    }

    /// Les suites de `*` ou de `_`, avec ce qu'elles peuvent faire (ouvrir, fermer).
    private static func runs(in ns: NSString, range: NSRange, excluded: [NSRange]) -> [Delimiter] {
        func isExcluded(_ index: Int) -> Bool { excluded.contains { NSLocationInRange(index, $0) } }
        func character(at index: Int) -> UInt16? {
            index >= range.location && index < NSMaxRange(range) ? ns.character(at: index) : nil
        }

        var result: [Delimiter] = []
        var index = range.location
        while index < NSMaxRange(range) {
            let unit = ns.character(at: index)
            guard unit == star || unit == underscore, !isExcluded(index) else {
                index += 1
                continue
            }
            var end = index + 1
            while end < NSMaxRange(range), ns.character(at: end) == unit, !isExcluded(end) { end += 1 }

            let before = character(at: index - 1)
            let after = character(at: end)
            let leftFlanking = !isSpace(after) && (!isPunctuation(after) || isSpace(before) || isPunctuation(before))
            let rightFlanking = !isSpace(before) && (!isPunctuation(before) || isSpace(after) || isPunctuation(after))
            let canOpen: Bool
            let canClose: Bool
            if unit == star {
                canOpen = leftFlanking
                canClose = rightFlanking
            } else {
                // `_` au milieu d'un mot (nom_de_fichier) ne met pas en italique.
                canOpen = leftFlanking && (!rightFlanking || isPunctuation(before))
                canClose = rightFlanking && (!leftFlanking || isPunctuation(after))
            }
            if canOpen || canClose {
                result.append(Delimiter(character: unit, start: index, end: end, originalCount: end - index, canOpen: canOpen, canClose: canClose))
            }
            index = end
        }
        return result
    }

    /// Début ou fin de ligne, espace.
    private static func isSpace(_ unit: UInt16?) -> Bool {
        guard let unit else { return true }
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func isPunctuation(_ unit: UInt16?) -> Bool {
        guard let unit, let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)
    }
}
