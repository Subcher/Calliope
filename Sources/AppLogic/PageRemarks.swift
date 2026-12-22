import Foundation

/// Élément d'une page web, tel que le donne l'accessibilité.
public struct PageNode: Sendable, Equatable {
    public enum Kind: Sendable {
        case text, field, container
        /// Bouton, lien, titre, menu : son texte n'est jamais une remarque.
        case control
    }

    public var kind: Kind
    public var text: String
    public var children: [PageNode]

    public init(_ kind: Kind, _ text: String = "", _ children: [PageNode] = []) {
        self.kind = kind
        self.text = text
        self.children = children
    }
}

/// Remarque trouvée dans la page.
public struct DetectedRemark: Sendable, Equatable, Hashable {
    /// Nom de l'élève, s'il est sur la même ligne.
    public var label: String
    public var text: String
    /// Fait partie de la colonne des remarques. Sinon, c'est à l'enseignant de décider.
    public var isLikely: Bool

    public init(label: String = "", text: String, isLikely: Bool = true) {
        self.label = label
        self.text = text
        self.isLikely = isLikely
    }
}

/// Retrouve les remarques des élèves dans une page dont on ne connaît pas la structure exacte.
///
/// Dans une liste d'élèves, la case « remarque » est toujours au même endroit de sa ligne : les
/// chemins de ces cases dans la page ne diffèrent que par le numéro de la ligne. On cherche donc le
/// groupe de cases de ce genre qui contient le plus de phrases.
public enum PageRemarks {
    private struct Leaf {
        var path: [Int]
        var text: String
        var isControl: Bool
    }

    private struct Column: Hashable {
        /// Chemin où le numéro de ligne est remplacé par -1.
        var pattern: [Int]
        var rowDepth: Int
    }

    public static func extract(from page: PageNode) -> [DetectedRemark] {
        var leaves: [Leaf] = []
        collect(page, path: [], into: &leaves)
        let sentences = leaves.filter { !$0.isControl && looksLikeSentence($0.text) }

        var counts: [Column: Int] = [:]
        for leaf in sentences {
            for depth in leaf.path.indices { counts[column(leaf.path, depth), default: 0] += 1 }
        }
        // À égalité, le choix reste le même d'une lecture à l'autre.
        let best = counts.filter { $0.value >= 3 }.max {
            ($0.value, $0.key.rowDepth, $1.key.pattern.description) < ($1.value, $1.key.rowDepth, $0.key.pattern.description)
        }?.key

        return leaves.compactMap { leaf in
            guard !leaf.isControl else { return nil }
            if let best {
                // Une case peut contenir un niveau de plus que les autres (plusieurs lignes, champ ouvert).
                let cell = Array(leaf.path.prefix(best.pattern.count))
                if cell.count == best.pattern.count, column(cell, best.rowDepth) == best {
                    guard !isHeader(leaf.text) else { return nil }
                    return DetectedRemark(label: label(for: leaf, rowDepth: best.rowDepth, in: leaves), text: leaf.text)
                }
                return looksLikeSentence(leaf.text) ? DetectedRemark(text: leaf.text, isLikely: false) : nil
            }
            return looksLikeSentence(leaf.text) ? DetectedRemark(text: leaf.text) : nil
        }
    }

    /// Remarques de `new` absentes de `old` : Pronote n'affiche parfois qu'une partie de la liste,
    /// on relit alors la page après l'avoir fait défiler. Deux élèves peuvent avoir la même remarque.
    public static func additions(_ new: [DetectedRemark], to old: [DetectedRemark]) -> [DetectedRemark] {
        func key(_ remark: DetectedRemark) -> [String] { [remark.label, remark.text] }
        var known = Dictionary(old.map { (key($0), 1) }, uniquingKeysWith: +)
        return new.filter { remark in
            guard let count = known[key(remark)], count > 0 else { return true }
            known[key(remark)] = count - 1
            return false
        }
    }

    private static func column(_ path: [Int], _ depth: Int) -> Column {
        var pattern = path
        pattern[depth] = -1
        return Column(pattern: pattern, rowDepth: depth)
    }

    private static func collect(_ node: PageNode, path: [Int], into leaves: inout [Leaf]) {
        func add(_ text: String, isControl: Bool = false) {
            let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { leaves.append(Leaf(path: path, text: text, isControl: isControl)) }
        }
        switch node.kind {
        case .text, .field: add(node.text)
        case .control: add(node.text, isControl: true)
        case .container:
            // Une remarque de plusieurs lignes arrive en plusieurs morceaux.
            if !node.children.isEmpty, node.children.allSatisfy({ $0.kind == .text }) {
                add(node.children.map(\.text).joined(separator: " "))
            } else {
                for (index, child) in node.children.enumerated() { collect(child, path: path + [index], into: &leaves) }
            }
        }
    }

    private static func looksLikeSentence(_ text: String) -> Bool {
        let words = text.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        guard text.count >= 10, words.count >= 2 else { return false }
        return words.count >= 5 || ".!?…".contains(text.last ?? " ")
    }

    private static func isHeader(_ text: String) -> Bool {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        return text.split(separator: " ").count <= 4 && (folded.hasPrefix("appreciation") || folded.hasPrefix("remarque"))
    }

    /// Premier texte de la ligne qui n'est ni un nombre ni une phrase : le nom de l'élève.
    private static func label(for leaf: Leaf, rowDepth: Int, in leaves: [Leaf]) -> String {
        let row = leaf.path.prefix(rowDepth + 1)
        return leaves.first {
            $0.path != leaf.path && $0.path.starts(with: row) && $0.text.count <= 60
                && $0.text.filter(\.isLetter).count >= 3 && !looksLikeSentence($0.text)
        }?.text ?? ""
    }
}
