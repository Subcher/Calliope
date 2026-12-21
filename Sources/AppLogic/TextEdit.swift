import Foundation

/// Une modification du texte : remplacer `range` par `replacement`, puis sélectionner `selection`.
/// Appliquée d'un seul coup par l'éditeur (une seule étape d'annulation).
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public var selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }

    /// Le texte complet après la modification (utile aux tests).
    public func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

/// Plusieurs petits changements sans chevauchement, regroupés en une seule `TextEdit`.
struct ChangeList {
    struct Change {
        var range: NSRange
        var replacement: String
    }

    private(set) var changes: [Change] = []

    var isEmpty: Bool { changes.isEmpty }

    mutating func replace(_ range: NSRange, with replacement: String) {
        changes.append(Change(range: range, replacement: replacement))
    }

    mutating func insert(_ text: String, at location: Int) {
        replace(NSRange(location: location, length: 0), with: text)
    }

    mutating func delete(_ range: NSRange) {
        replace(range, with: "")
    }

    /// Position d'un point du texte d'origine après les changements.
    /// `afterInsertions` : une insertion faite exactement à cette position la repousse après elle.
    func map(_ position: Int, afterInsertions: Bool) -> Int {
        var delta = 0
        for change in changes {
            let added = (change.replacement as NSString).length
            if change.range.length == 0 {
                if change.range.location < position || (change.range.location == position && afterInsertions) {
                    delta += added
                }
            } else if NSMaxRange(change.range) <= position {
                delta += added - change.range.length
            } else if change.range.location < position {
                // Position dans une partie remplacée : ramenée au début (ou à la fin) du remplacement.
                delta += change.range.location - position + (afterInsertions ? added : 0)
            }
        }
        return position + delta
    }

    /// Une seule modification qui couvre `block` (lequel contient tous les changements).
    func edit(in ns: NSString, block: NSRange, selection: NSRange) -> TextEdit {
        let sorted = changes.sorted {
            ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length)
        }
        var output = ""
        var cursor = block.location
        for change in sorted {
            output += ns.substring(with: NSRange(location: cursor, length: change.range.location - cursor))
            output += change.replacement
            cursor = NSMaxRange(change.range)
        }
        output += ns.substring(with: NSRange(location: cursor, length: NSMaxRange(block) - cursor))
        return TextEdit(range: block, replacement: output, selection: selection)
    }
}

extension NSString {
    /// Les lignes (sans leur fin de ligne) qui recoupent `range`. Une ligne vide finale compte.
    public func lines(in range: NSRange) -> [NSRange] {
        // Boucle explicite : sous Linux, enumerateSubstrings ignore les bornes demandées.
        let block = paragraphRange(for: range)
        var lines: [NSRange] = []
        var location = block.location
        repeat {
            var start = 0, end = 0, contentsEnd = 0
            getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            lines.append(NSRange(location: start, length: contentsEnd - start))
            location = end
        } while location < NSMaxRange(block)
        return lines
    }
}
