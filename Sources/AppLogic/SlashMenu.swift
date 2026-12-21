import Foundation

/// Commandes du menu « / » (tapé en début de ligne), comme dans Notion.
public enum SlashCommand: Hashable, Sendable, CaseIterable {
    case heading1, heading2, heading3
    case bullet, numbered, todo
    case callout(CalloutKind)
    case quote, table, divider, image

    public static var allCases: [SlashCommand] {
        [.heading1, .heading2, .heading3, .bullet, .numbered, .todo]
            + CalloutKind.allCases.map(SlashCommand.callout)
            + [.quote, .table, .divider, .image]
    }

    public var title: String {
        switch self {
        case .heading1: "Titre 1"
        case .heading2: "Titre 2"
        case .heading3: "Titre 3"
        case .bullet: "Liste à puces"
        case .numbered: "Liste numérotée"
        case .todo: "Liste de tâches"
        case let .callout(kind): "Encadré \(kind.title.lowercased())"
        case .quote: "Citation"
        case .table: "Tableau"
        case .divider: "Séparateur"
        case .image: "Image"
        }
    }

    public var subtitle: String {
        switch self {
        case .heading1: "Grand titre de partie"
        case .heading2: "Titre moyen"
        case .heading3: "Petit titre"
        case .bullet: "Liste simple"
        case .numbered: "Étapes dans l'ordre"
        case .todo: "Cases à cocher"
        case let .callout(kind): "\(kind.emoji) Bloc coloré qui ressort"
        case .quote: "Citation d'artiste, extrait"
        case .table: "Grille de cases"
        case .divider: "Trait entre deux parties"
        case .image: "Depuis un fichier"
        }
    }

    /// Nom d'un symbole SF Symbols.
    public var symbol: String {
        switch self {
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .todo: "checklist"
        case .callout: "text.bubble"
        case .quote: "text.quote"
        case .table: "tablecells"
        case .divider: "minus"
        case .image: "photo"
        }
    }

    /// Mots qui trouvent la commande, en plus du titre (sans accents ni majuscules).
    var keywords: [String] {
        switch self {
        case .heading1: ["h1", "titre", "title", "heading"]
        case .heading2: ["h2", "titre", "title", "heading", "sous-titre"]
        case .heading3: ["h3", "titre", "title", "heading", "sous-titre"]
        case .bullet: ["liste", "puce", "bullet", "ul"]
        case .numbered: ["liste", "numero", "nombre", "ol", "etape"]
        case .todo: ["tache", "todo", "case", "cocher", "checklist", "liste"]
        case let .callout(kind): ["encadre", "callout", "bloc", "info", kind.rawValue, CalloutKind.normalized(kind.title)]
        case .quote: ["citation", "quote", "cite"]
        case .table: ["tableau", "table", "grille"]
        case .divider: ["separateur", "ligne", "trait", "hr", "divider"]
        case .image: ["image", "photo", "illustration", "img"]
        }
    }

    /// Les commandes qui correspondent à ce qui est tapé après « / ».
    public static func matching(_ query: String) -> [SlashCommand] {
        let query = CalloutKind.normalized(query)
        guard !query.isEmpty else { return allCases }
        return allCases.filter { command in
            let words = [CalloutKind.normalized(command.title)] + command.keywords
            return words.contains { word in
                word.hasPrefix(query) || word.split(separator: " ").contains { $0.hasPrefix(query) }
            }
        }
    }
}

extension CalloutKind {
    /// Minuscules, sans accents.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .trimmingCharacters(in: .whitespaces)
    }
}

public enum SlashMenu {
    /// Le « / » tapé en début de ligne, avec ce qui le suit jusqu'au curseur :
    /// `nil` si le menu ne doit pas être affiché.
    public static func trigger(in text: String, caret: NSRange) -> NSRange? {
        guard caret.length == 0 else { return nil }
        let ns = text as NSString
        guard caret.location <= ns.length else { return nil }
        let line = ns.lines(in: NSRange(location: caret.location, length: 0))[0]
        var slash = line.location
        while slash < caret.location, [32, 9].contains(ns.character(at: slash)) { slash += 1 }
        guard slash < caret.location, ns.character(at: slash) == 47 /* / */ else { return nil }
        let range = NSRange(location: slash, length: caret.location - slash)
        let query = ns.substring(with: NSRange(location: slash + 1, length: range.length - 1))
        guard query.count <= 24, !query.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        return range
    }

    /// Ce que tape la personne après « / ».
    public static func query(in text: String, trigger: NSRange) -> String {
        (text as NSString).substring(with: NSRange(location: trigger.location + 1, length: trigger.length - 1))
    }

    /// Ce que fait la commande dans le texte. `trigger` : le « / » et ce qui le suit.
    ///
    /// Tableau et image ne font ici que retirer « /… » : l'éditeur ouvre ensuite leur fenêtre.
    public static func edit(for command: SlashCommand, in text: String, trigger: NSRange) -> TextEdit {
        let ns = text as NSString
        let line = ns.lines(in: NSRange(location: trigger.location, length: 0))[0]
        let rest = ns.substring(with: NSRange(location: NSMaxRange(trigger), length: NSMaxRange(line) - NSMaxRange(trigger)))
        let indent = ns.substring(with: NSRange(location: line.location, length: trigger.location - line.location))

        func lineEdit(_ prefix: String, indented: Bool = true) -> TextEdit {
            let start = (indented ? indent : "") + prefix
            return TextEdit(
                range: line,
                replacement: start + rest,
                selection: NSRange(location: line.location + (start as NSString).length, length: 0)
            )
        }

        switch command {
        case .heading1: return lineEdit("# ", indented: false)
        case .heading2: return lineEdit("## ", indented: false)
        case .heading3: return lineEdit("### ", indented: false)
        case .bullet: return lineEdit("- ")
        case .numbered: return lineEdit("1. ")
        case .todo: return lineEdit("- [ ] ")
        case let .callout(kind): return lineEdit(kind.marker, indented: false)
        case .quote: return lineEdit("> ", indented: false)
        case .divider:
            // `***` et non `---` : sous une ligne de texte, `---` en ferait un titre en Markdown.
            let hasNextLine = NSMaxRange(line) < ns.length
            let replacement = "***" + (rest.isEmpty ? "" : "\n" + rest) + (hasNextLine ? "" : "\n")
            let caret = line.location + 4
            return TextEdit(range: line, replacement: replacement, selection: NSRange(location: caret, length: 0))
        case .table, .image:
            return TextEdit(range: trigger, replacement: "", selection: NSRange(location: trigger.location, length: 0))
        }
    }

    /// Insère un bloc de lignes entières (tableau, image) à la place de la ligne du curseur
    /// si elle est vide, sinon après elle ; le curseur va sur la ligne qui suit le bloc.
    public static func insertBlock(_ block: String, in text: String, at location: Int) -> TextEdit {
        let ns = text as NSString
        let line = ns.lines(in: NSRange(location: min(location, ns.length), length: 0))[0]
        let lineIsEmpty = ns.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty
        let hasNextLine = NSMaxRange(line) < ns.length
        if lineIsEmpty {
            let replacement = block + "\n"
            let range = hasNextLine ? NSRange(location: line.location, length: line.length + 1) : line
            let caret = line.location + (replacement as NSString).length
            return TextEdit(range: range, replacement: replacement, selection: NSRange(location: caret, length: 0))
        }
        let replacement = "\n" + block + (hasNextLine ? "" : "\n")
        let caret = NSMaxRange(line) + (replacement as NSString).length + (hasNextLine ? 1 : 0)
        return TextEdit(range: NSRange(location: NSMaxRange(line), length: 0), replacement: replacement, selection: NSRange(location: caret, length: 0))
    }
}
