#if canImport(CoreGraphics)
import CoreGraphics
#endif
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
    /// Position à l'écran (y vers le bas), si elle est connue.
    public var frame: CGRect?

    public init(_ kind: Kind, _ text: String = "", _ children: [PageNode] = [], frame: CGRect? = nil) {
        self.kind = kind
        self.text = text
        self.children = children
        self.frame = frame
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
/// groupe de cases de ce genre qui contient le plus de phrases, en commençant par celles qui sont
/// sous l'en-tête demandé (« Appréciations générales »).
public enum PageRemarks {
    private struct Leaf {
        var path: [Int]
        var text: String
        var isControl: Bool
        var frame: CGRect?
    }

    private struct Column: Hashable {
        /// Chemin où le numéro de ligne est remplacé par -1.
        var pattern: [Int]
        var rowDepth: Int
    }

    /// - Parameter headers: débuts possibles de l'en-tête de la colonne, sans accents ni majuscules.
    public static func extract(from page: PageNode, headers: [String] = []) -> [DetectedRemark] {
        var leaves: [Leaf] = []
        collect(page, path: [], into: &leaves)
        let sentences = leaves.filter { !$0.isControl && looksLikeSentence($0.text) }

        let titles = leaves.filter { leaf in
            leaf.text.count <= 60 && headers.contains { fold(leaf.text).contains($0) }
        }
        // Le même texte peut aussi être dans un menu : l'en-tête est le plus proche du tableau.
        let groups = titles
            .sorted { ($0.frame?.minY ?? -.infinity) > ($1.frame?.minY ?? -.infinity) }
            .map { title in sentences.filter { isBelow(title, $0) } }
        let best = groups.lazy.compactMap { bestColumn($0, minimum: 3) }.first
            ?? groups.lazy.compactMap { bestColumn($0, minimum: 2) }.first
            ?? bestColumn(sentences, minimum: 3)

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

    /// La page affiche-t-elle encore les remarques lues ? Deux élèves peuvent en avoir quelques-unes
    /// en commun : il en faut plus de la moitié.
    public static func isSamePage(_ read: [String], shown: [String]) -> Bool {
        let shown = Set(shown)
        return read.filter(shown.contains).count * 2 > read.count
    }

    private static func bestColumn(_ leaves: [Leaf], minimum: Int) -> Column? {
        var counts: [Column: Int] = [:]
        for leaf in leaves {
            for depth in leaf.path.indices { counts[column(leaf.path, depth), default: 0] += 1 }
        }
        // À égalité, le choix reste le même d'une lecture à l'autre.
        return counts.filter { $0.value >= minimum }.max {
            ($0.value, $0.key.rowDepth, $1.key.pattern.description) < ($1.value, $1.key.rowDepth, $0.key.pattern.description)
        }?.key
    }

    /// Le texte est-il dans la colonne de cet en-tête ? D'après la position à l'écran, sinon d'après
    /// la place dans la page (même case, autre ligne).
    private static func isBelow(_ title: Leaf, _ leaf: Leaf) -> Bool {
        if let header = title.frame, let frame = leaf.frame, header.width > 0, frame.width > 0 {
            return frame.minY >= header.minY && header.minX < frame.maxX && frame.minX < header.maxX && title.path != leaf.path
        }
        return title.path.count == leaf.path.count && zip(title.path, leaf.path).filter { $0 != $1 }.count == 1
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    private static func column(_ path: [Int], _ depth: Int) -> Column {
        var pattern = path
        pattern[depth] = -1
        return Column(pattern: pattern, rowDepth: depth)
    }

    private static func collect(_ node: PageNode, path: [Int], inControl: Bool = false, into leaves: inout [Leaf]) {
        func add(_ text: String, isControl: Bool = inControl) {
            let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { leaves.append(Leaf(path: path, text: text, isControl: isControl, frame: node.frame ?? node.children.first?.frame)) }
        }
        switch node.kind {
        case .text, .field: add(node.text)
        case .control:
            add(node.text, isControl: true)
            for (index, child) in node.children.enumerated() {
                collect(child, path: path + [index], inControl: true, into: &leaves)
            }
        case .container:
            // Une remarque de plusieurs lignes arrive en plusieurs morceaux.
            if !node.children.isEmpty, node.children.allSatisfy({ $0.kind == .text }) {
                add(node.children.map(\.text).joined(separator: " "))
            } else {
                for (index, child) in node.children.enumerated() { collect(child, path: path + [index], inControl: inControl, into: &leaves) }
            }
        }
    }

    private static func looksLikeSentence(_ text: String) -> Bool {
        let words = text.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        guard text.count >= 10, words.count >= 2 else { return false }
        return words.count >= 5 || ".!?…".contains(text.last ?? " ")
    }

    private static func isHeader(_ text: String) -> Bool {
        let folded = fold(text)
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
