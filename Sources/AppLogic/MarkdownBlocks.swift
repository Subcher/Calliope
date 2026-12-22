import Foundation

/// Types d'encadrés, au format des encadrés d'Obsidian et de GitHub (`> [!note]`).
public enum CalloutKind: String, CaseIterable, Sendable {
    case note, important, warning, tip

    /// Nom affiché dans Calliope.
    public var title: String {
        switch self {
        case .note: "Note"
        case .important: "Consigne"
        case .warning: "Attention"
        case .tip: "Matériel"
        }
    }

    public var emoji: String {
        switch self {
        case .note: "💡"
        case .important: "📌"
        case .warning: "⚠️"
        case .tip: "🎨"
        }
    }

    /// Début de la première ligne : `> [!note] `.
    public var marker: String { "> [!\(rawValue)] " }

    /// Types inconnus (`[!info]`, `[!abstract]`…) : affichés comme une note.
    public init(marker: String) {
        switch marker.lowercased() {
        case "important", "consigne": self = .important
        case "warning", "caution", "danger", "attention": self = .warning
        case "tip", "materiel", "matériel", "hint": self = .tip
        default: self = .note
        }
    }
}

/// Bloc qui occupe une ou plusieurs lignes entières.
public struct MarkdownBlock: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Tableau : affiché en grille, modifié dans une fenêtre.
        case table
        /// `![légende](chemin)` seul sur sa ligne.
        case image(alt: String, path: String)
        /// `***`, `---` ou `___`.
        case divider
        /// `> [!note] …` puis les lignes `> …` qui suivent.
        case callout(CalloutKind)
    }

    public var kind: Kind
    /// Les lignes du bloc, sans la fin de ligne finale.
    public var range: NSRange

    public init(kind: Kind, range: NSRange) {
        self.kind = kind
        self.range = range
    }

    /// Tableau, image, séparateur : on ne les modifie pas caractère par caractère.
    public var isAtomic: Bool {
        if case .callout = kind { return false }
        return true
    }
}

extension MarkdownStyle {
    /// Les blocs de plusieurs lignes (ou dessinés à part) : tableaux, images, séparateurs, encadrés.
    public static func blocks(in text: String) -> [MarkdownBlock] {
        let ns = text as NSString
        let lines = ns.allLines()
        var blocks: [MarkdownBlock] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if index + 1 < lines.count, BlockPattern.matches(BlockPattern.tableRow, ns, line),
               BlockPattern.matches(BlockPattern.tableSeparator, ns, lines[index + 1]) {
                var end = index + 1
                while end + 1 < lines.count, BlockPattern.matches(BlockPattern.tableRow, ns, lines[end + 1]) { end += 1 }
                blocks.append(MarkdownBlock(kind: .table, range: NSUnionRange(line, lines[end])))
                index = end + 1
                continue
            }
            if let match = BlockPattern.image.firstMatch(in: text, range: line) {
                let alt = ns.substring(with: match.range(at: 1))
                let path = ns.substring(with: match.range(at: 2))
                blocks.append(MarkdownBlock(kind: .image(alt: alt, path: path), range: line))
            } else if BlockPattern.matches(BlockPattern.divider, ns, line) {
                blocks.append(MarkdownBlock(kind: .divider, range: line))
            } else if let match = BlockPattern.calloutHeader.firstMatch(in: text, range: line) {
                let kind = CalloutKind(marker: ns.substring(with: match.range(at: 1)))
                var end = index
                while end + 1 < lines.count, BlockPattern.matches(BlockPattern.quoteLine, ns, lines[end + 1]),
                      !BlockPattern.matches(BlockPattern.calloutHeader, ns, lines[end + 1]) {
                    end += 1
                }
                blocks.append(MarkdownBlock(kind: .callout(kind), range: NSUnionRange(line, lines[end])))
                index = end + 1
                continue
            }
            index += 1
        }
        return blocks
    }
}

enum BlockPattern {
    nonisolated(unsafe) static let tableRow = regex(#"^[ \t]*\|.*\|[ \t]*$"#)
    nonisolated(unsafe) static let tableSeparator = regex(#"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#)
    nonisolated(unsafe) static let image = regex(#"^[ \t]*!\[([^\]\n]*)\]\(([^)\s]+)\)[ \t]*$"#)
    nonisolated(unsafe) static let divider = regex(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)
    nonisolated(unsafe) static let calloutHeader = regex(#"^>[ \t]?\[!([A-Za-zÀ-ÿ]+)\][ \t]?"#)
    nonisolated(unsafe) static let quoteLine = regex(#"^>[ \t]?"#)

    static func matches(_ pattern: NSRegularExpression, _ ns: NSString, _ line: NSRange) -> Bool {
        pattern.firstMatch(in: ns as String, range: line) != nil
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }
}

extension NSString {
    /// Toutes les lignes, sans leur fin de ligne. Un texte vide a une ligne vide ;
    /// un texte qui finit par une fin de ligne a une dernière ligne vide.
    func allLines() -> [NSRange] {
        var lines: [NSRange] = []
        var location = 0
        while location < length {
            var start = 0, end = 0, contentsEnd = 0
            getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            lines.append(NSRange(location: start, length: contentsEnd - start))
            location = end
        }
        if length == 0 || [10, 13].contains(character(at: length - 1)) {
            lines.append(NSRange(location: length, length: 0))
        }
        return lines
    }
}

// MARK: - Tableaux

/// Tableau Markdown (`| a | b |`) : en-tête et lignes de cases, toujours rectangulaire.
public struct MarkdownTable: Equatable, Sendable {
    public var header: [String]
    public var rows: [[String]]

    public init(header: [String], rows: [[String]]) {
        self.header = header
        self.rows = rows
        normalize()
    }

    /// Tableau proposé par le menu « / ».
    public static let starter = MarkdownTable(header: ["Colonne 1", "Colonne 2", "Colonne 3"], rows: [["", "", ""], ["", "", ""]])

    public var columnCount: Int { header.count }

    /// Lit un tableau (la ligne de séparation `|---|` est ignorée).
    public init?(markdown: String) {
        let lines = markdown.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        let ns = lines[1] as NSString
        guard BlockPattern.matches(BlockPattern.tableSeparator, ns, NSRange(location: 0, length: ns.length)) else { return nil }
        self.init(header: Self.cells(lines[0]), rows: lines.dropFirst(2).map(Self.cells))
    }

    /// Markdown, colonnes alignées pour rester lisible dans un autre éditeur.
    public var markdown: String {
        let escapedHeader = header.map(Self.escape)
        let escapedRows = rows.map { $0.map(Self.escape) }
        let widths = (0..<columnCount).map { column in
            max(3, ([escapedHeader] + escapedRows).map { $0[column].count }.max() ?? 0)
        }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { column, cell in
                cell + String(repeating: " ", count: widths[column] - cell.count)
            }.joined(separator: " | ") + " |"
        }
        let separator = "| " + widths.map { String(repeating: "-", count: $0) }.joined(separator: " | ") + " |"
        return ([line(escapedHeader), separator] + escapedRows.map(line)).joined(separator: "\n")
    }

    // MARK: Style commun (fenêtre du tableau)

    /// Sépare le style partagé par toutes les cases non vides, pour les modifier sans voir de balises.
    /// Si les cases ont des styles différents, elles sont laissées telles quelles.
    public func separatingStyle() -> (table: MarkdownTable, style: ColorStyle) {
        let filled = ([header] + rows).joined().filter { !$0.isEmpty }.map(ColorMarkup.segments)
        guard let style = filled.first?.first?.style, !style.isEmpty,
              filled.allSatisfy({ $0.count == 1 && $0[0].style == style })
        else { return (self, ColorStyle()) }
        return (mapCells { ColorMarkup.segments(in: $0).map(\.text).joined() }, style)
    }

    public func applying(_ style: ColorStyle) -> MarkdownTable {
        guard !style.isEmpty else { return self }
        return mapCells { cell in
            let text = cell.trimmingCharacters(in: .whitespaces)
            // Une case qui a déjà ses propres balises les garde.
            return text.isEmpty || text.contains("<span ") ? cell : "<span style=\"\(style.css)\">\(text)</span>"
        }
    }

    private func mapCells(_ transform: (String) -> String) -> MarkdownTable {
        MarkdownTable(header: header.map(transform), rows: rows.map { $0.map(transform) })
    }

    // MARK: Modifications (fenêtre du tableau)

    public mutating func addRow(at index: Int? = nil) {
        rows.insert(Array(repeating: "", count: columnCount), at: min(index ?? rows.count, rows.count))
    }

    public mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    public mutating func addColumn(at index: Int? = nil) {
        let position = min(index ?? columnCount, columnCount)
        header.insert("Colonne \(columnCount + 1)", at: position)
        for row in rows.indices { rows[row].insert("", at: position) }
    }

    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, header.indices.contains(index) else { return }
        header.remove(at: index)
        for row in rows.indices { rows[row].remove(at: index) }
    }

    private mutating func normalize() {
        if header.isEmpty { header = [""] }
        let count = max(header.count, rows.map(\.count).max() ?? 0)
        header += Array(repeating: "", count: count - header.count)
        rows = rows.map { $0 + Array(repeating: "", count: count - $0.count) }
    }

    /// Les cases d'une ligne `| a | b |` (`\|` reste une barre dans la case).
    static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in text {
            if escaped {
                current.append(character == "|" ? "|" : "\\\(character)")
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func escape(_ cell: String) -> String {
        cell.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Liste de tâches

public enum TaskList {
    nonisolated(unsafe) static let pattern = try! NSRegularExpression(
        pattern: #"^([ \t]*)([-*+])[ \t]+\[([ xX])\](?:[ \t]+|$)"#,
        options: [.anchorsMatchLines]
    )

    /// Coche ou décoche la tâche de la ligne qui contient `location`.
    public static func toggle(in text: String, at location: Int) -> TextEdit? {
        let ns = text as NSString
        let line = ns.lines(in: NSRange(location: min(location, ns.length), length: 0))[0]
        guard let match = pattern.firstMatch(in: text, range: line) else { return nil }
        let box = match.range(at: 3)
        let checked = ns.substring(with: box) != " "
        return TextEdit(range: box, replacement: checked ? " " : "x", selection: NSRange(location: NSMaxRange(line), length: 0))
    }
}
