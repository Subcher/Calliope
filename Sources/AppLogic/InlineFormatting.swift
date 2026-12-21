import Foundation

/// Gras, italique, barré, code : ajoutés ou retirés autour de la sélection, comme dans Notion.
public enum InlineStyle: CaseIterable, Sendable {
    case bold, italic, strikethrough, code

    public var marker: String {
        switch self {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .code: "`"
        }
    }

    var markerUnit: UInt16 { marker.utf16.first! }

    /// Longueurs de suites de marqueurs qui signifient « ce style est présent »
    /// (`***` = gras + italique).
    var presentRuns: Set<Int> {
        switch self {
        case .bold: [2, 3]
        case .italic: [1, 3]
        case .strikethrough: [2]
        case .code: [1]
        }
    }
}

/// Types de bloc (menu « Texte ▾ » de la barre de mise en forme).
public enum BlockKind: CaseIterable, Sendable, Equatable {
    case text, heading1, heading2, heading3, bullet, numbered, todo, quote, callout

    public var title: String {
        switch self {
        case .text: "Texte"
        case .heading1: "Titre 1"
        case .heading2: "Titre 2"
        case .heading3: "Titre 3"
        case .bullet: "Liste à puces"
        case .numbered: "Liste numérotée"
        case .todo: "Liste de tâches"
        case .quote: "Citation"
        case .callout: "Encadré"
        }
    }

    func prefix(number: Int) -> String {
        switch self {
        case .text: ""
        case .heading1: "# "
        case .heading2: "## "
        case .heading3: "### "
        case .bullet: "- "
        case .numbered: "\(number). "
        case .todo: "- [ ] "
        case .quote: "> "
        case .callout: CalloutKind.note.marker
        }
    }
}

public enum InlineFormatting {
    // MARK: Gras, italique…

    /// Le style est-il présent sur toute la sélection ?
    public static func isApplied(_ style: InlineStyle, in text: String, selection: NSRange) -> Bool {
        let ns = text as NSString
        let parts = portions(in: ns, selection: selection)
        return !parts.isEmpty && parts.allSatisfy { state(of: style, in: ns, portion: $0) != .absent }
    }

    /// Ajoute le style à la sélection, ou le retire s'il est déjà partout.
    /// Sans sélection : insère la paire de marqueurs et place le curseur entre les deux.
    public static func toggle(_ style: InlineStyle, in text: String, selection: NSRange) -> TextEdit? {
        let ns = text as NSString
        let marker = style.marker
        let length = (marker as NSString).length
        if selection.length == 0 {
            return TextEdit(
                range: selection,
                replacement: marker + marker,
                selection: NSRange(location: selection.location + length, length: 0)
            )
        }
        let parts = portions(in: ns, selection: selection)
        guard !parts.isEmpty else { return nil }
        let states = parts.map { state(of: style, in: ns, portion: $0) }
        let removing = states.allSatisfy { $0 != .absent }

        var changes = ChangeList()
        var inner: [NSRange] = []
        for (portion, state) in zip(parts, states) {
            switch (removing, state) {
            case (true, .around):
                changes.delete(NSRange(location: portion.location - length, length: length))
                changes.delete(NSRange(location: NSMaxRange(portion), length: length))
                inner.append(portion)
            case (true, .inside):
                changes.delete(NSRange(location: portion.location, length: length))
                changes.delete(NSRange(location: NSMaxRange(portion) - length, length: length))
                inner.append(NSRange(location: portion.location + length, length: portion.length - 2 * length))
            case (false, .absent):
                changes.insert(marker, at: portion.location)
                changes.insert(marker, at: NSMaxRange(portion))
                inner.append(portion)
            default:
                inner.append(portion)
            }
        }
        let block = ns.paragraphRange(for: selection)
        let start = changes.map(inner.first!.location, afterInsertions: true)
        let end = changes.map(NSMaxRange(inner.last!), afterInsertions: false)
        var edit = changes.edit(in: ns, block: block, selection: NSRange())
        edit.selection = NSRange(location: start, length: max(0, end - start))
        return edit
    }

    private enum State { case absent, around, inside }

    /// Marqueurs juste autour de la partie (`**[gras]**`) ou dedans (`[**gras**]`) ?
    private static func state(of style: InlineStyle, in ns: NSString, portion: NSRange) -> State {
        let unit = style.markerUnit
        var before = 0
        while portion.location - before - 1 >= 0, ns.character(at: portion.location - before - 1) == unit { before += 1 }
        var after = 0
        while NSMaxRange(portion) + after < ns.length, ns.character(at: NSMaxRange(portion) + after) == unit { after += 1 }
        if style.presentRuns.contains(before), style.presentRuns.contains(after) { return .around }

        var leading = 0
        while leading < portion.length, ns.character(at: portion.location + leading) == unit { leading += 1 }
        var trailing = 0
        while trailing < portion.length - leading, ns.character(at: NSMaxRange(portion) - trailing - 1) == unit { trailing += 1 }
        if style.presentRuns.contains(leading), style.presentRuns.contains(trailing),
           portion.length > leading + trailing {
            return .inside
        }
        return .absent
    }

    /// La sélection découpée par ligne, sans le début de bloc (`## `, `- `…) ni les espaces aux bords :
    /// le Markdown n'accepte pas `** gras**`, ni un style qui traverse une fin de ligne.
    static func portions(in ns: NSString, selection: NSRange) -> [NSRange] {
        ns.lines(in: selection).compactMap { line in
            let contentStart = line.location + blockPrefix(in: ns, line: line).prefixEnd
            var start = max(selection.location, contentStart)
            var end = min(NSMaxRange(selection), NSMaxRange(line))
            while start < end, isSpace(ns.character(at: start)) { start += 1 }
            while end > start, isSpace(ns.character(at: end - 1)) { end -= 1 }
            return end > start ? NSRange(location: start, length: end - start) : nil
        }
    }

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 32 || unit == 9 }

    // MARK: Types de bloc

    /// Le type du bloc où se trouve `location`.
    public static func blockKind(in text: String, at location: Int) -> BlockKind {
        let ns = text as NSString
        let line = ns.lines(in: NSRange(location: min(location, ns.length), length: 0))[0]
        return blockPrefix(in: ns, line: line).kind
    }

    /// Transforme les lignes sélectionnées en un autre type de bloc (titre, liste…).
    public static func setBlock(_ kind: BlockKind, in text: String, selection: NSRange) -> TextEdit {
        let ns = text as NSString
        var lines = ns.lines(in: selection)
        if lines.count > 1 {
            lines = lines.filter { line in
                !ns.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty
            }
        }
        var changes = ChangeList()
        var firstContent = selection.location
        for (index, line) in lines.enumerated() {
            let prefix = blockPrefix(in: ns, line: line)
            let range = NSRange(location: line.location + prefix.indent, length: prefix.prefixEnd - prefix.indent)
            if index == 0 { firstContent = line.location + prefix.prefixEnd }
            changes.replace(range, with: kind.prefix(number: index + 1))
        }
        let block = ns.paragraphRange(for: selection)
        let start = changes.map(max(selection.location, firstContent), afterInsertions: true)
        let end = max(start, changes.map(NSMaxRange(selection), afterInsertions: true))
        var edit = changes.edit(in: ns, block: block, selection: NSRange())
        edit.selection = NSRange(location: start, length: selection.length == 0 ? 0 : end - start)
        return edit
    }

    nonisolated(unsafe) private static let prefixPattern = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:(#{1,6})[ \t]+|(>[ \t]?\[![A-Za-zÀ-ÿ]+\][ \t]?)|(>)[ \t]?|([-*+])[ \t]+\[[ xX]\](?:[ \t]+|$)|([-*+])[ \t]+|(\d+)[.)][ \t]+)"#
    )

    /// Début de bloc d'une ligne : retrait, fin du préfixe (`## `, `- `…) et type.
    static func blockPrefix(in ns: NSString, line: NSRange) -> (indent: Int, prefixEnd: Int, kind: BlockKind) {
        guard let match = prefixPattern.firstMatch(in: ns as String, range: line) else {
            var indent = 0
            while indent < line.length, isSpace(ns.character(at: line.location + indent)) { indent += 1 }
            return (indent, indent, .text)
        }
        let indent = match.range(at: 1).length
        let end = match.range.length
        let kind: BlockKind
        if match.range(at: 2).location != NSNotFound {
            switch match.range(at: 2).length {
            case 1: kind = .heading1
            case 2: kind = .heading2
            default: kind = .heading3
            }
        } else if match.range(at: 3).location != NSNotFound {
            kind = .callout
        } else if match.range(at: 4).location != NSNotFound {
            kind = .quote
        } else if match.range(at: 5).location != NSNotFound {
            kind = .todo
        } else if match.range(at: 6).location != NSNotFound {
            // « *** » ou « - - - » sont des séparateurs, pas des puces.
            let rest = ns.substring(with: line).trimmingCharacters(in: .whitespaces)
            if Set(rest.replacingOccurrences(of: " ", with: "")).count == 1, rest.count >= 3 {
                return (indent, indent, .text)
            }
            kind = .bullet
        } else {
            kind = .numbered
        }
        return (indent, end, kind)
    }
}
