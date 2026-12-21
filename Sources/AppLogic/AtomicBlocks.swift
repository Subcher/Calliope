import Foundation

/// Tableaux, images, séparateurs : des blocs d'un seul tenant, comme dans Notion.
/// Le curseur ne va pas « dedans » : il les sélectionne en entier ; ⌫ les supprime en entier.
public enum AtomicBlocks {
    public static func ranges(in text: String) -> [NSRange] {
        MarkdownStyle.blocks(in: text).filter(\.isAtomic).map(\.range)
    }

    // MARK: Curseur

    /// Nouvelle sélection quand le curseur arrive sur un bloc.
    public static func adjustSelection(from old: NSRange, to new: NSRange, blocks: [NSRange], length: Int) -> NSRange {
        guard new.length == 0 else { return new }
        guard let block = blocks.first(where: { new.location >= $0.location && new.location <= NSMaxRange($0) }) else { return new }
        if old == block {
            // Le bloc était sélectionné : on en sort dans le sens du déplacement.
            if new.location > block.location || new.location == NSMaxRange(block) {
                return NSMaxRange(block) < length ? NSRange(location: NSMaxRange(block) + 1, length: 0) : block
            }
            return block.location > 0 ? NSRange(location: block.location - 1, length: 0) : block
        }
        return block
    }

    // MARK: Modifications

    public enum Action: Equatable, Sendable {
        /// La modification ne touche aucun bloc.
        case proceed
        /// Rien à faire (taper sur un tableau sélectionné, par exemple).
        case ignore
        /// Sélectionner ce bloc au lieu d'effacer (⌫ juste après une image, par exemple).
        case select(NSRange)
        /// Faire cette modification à la place.
        case replace(NSRange, with: String)
    }

    public static func action(replacing range: NSRange, with replacement: String, in text: String, blocks: [NSRange]) -> Action {
        let ns = text as NSString
        for block in blocks {
            let end = NSMaxRange(block)
            if range.length == 0 {
                // Saisie au début du bloc : sur une nouvelle ligne au-dessus.
                if range.location == block.location {
                    return replacement == "\n" || replacement.isEmpty
                        ? .proceed
                        : .replace(range, with: replacement + "\n")
                }
                if range.location > block.location, range.location <= end { return .ignore }
                continue
            }
            if range == block {
                guard replacement.isEmpty else { return .ignore }
                // Le bloc et sa fin de ligne.
                if end < ns.length { return .replace(NSRange(location: block.location, length: block.length + 1), with: "") }
                if block.location > 0 { return .replace(NSRange(location: block.location - 1, length: block.length + 1), with: "") }
                return .replace(block, with: "")
            }
            if replacement.isEmpty, range.length == 1 {
                // ⌫ au début de la ligne d'après, ⌦ à la fin de la ligne d'avant : on sélectionne le bloc
                // (sauf si cette ligne est vide : elle disparaît simplement).
                if range.location == end, !lineIsEmpty(ns, at: end + 1) { return .select(block) }
                if NSMaxRange(range) == block.location, range.location > 0, !lineIsEmpty(ns, at: range.location - 1) {
                    return .select(block)
                }
            }
            let overlap = NSIntersectionRange(range, block).length > 0
            let contains = range.location <= block.location && NSMaxRange(range) >= end
            if overlap, !contains {
                // Sélection à cheval sur un bloc : le bloc part en entier.
                return .replace(NSUnionRange(range, block), with: replacement)
            }
        }
        return .proceed
    }

    private static func lineIsEmpty(_ ns: NSString, at location: Int) -> Bool {
        guard location >= 0, location <= ns.length else { return true }
        let line = ns.lines(in: NSRange(location: location, length: 0))[0]
        return ns.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty
    }
}
