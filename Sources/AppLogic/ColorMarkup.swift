import Foundation

/// Couleurs du texte et du fond, et police, façon Notion.
///
/// Le Markdown n'a ni couleurs ni polices : on utilise une balise HTML, que la plupart des logiciels
/// Markdown (et l'export PDF) affichent en couleur :
/// `<span style="color:#D44C47;background-color:#FBF3DB">texte</span>`.
/// Dans l'éditeur, ces balises sont toujours cachées. Elles ne traversent jamais une fin de ligne.
public struct ColorStyle: Equatable, Hashable, Sendable {
    /// Couleur du texte (« #RRGGBB »), ou `nil` pour la couleur par défaut.
    public var text: String?
    /// Couleur du fond, ou `nil` pour aucun fond.
    public var background: String?
    /// Police (nom de famille), ou `nil` pour celle par défaut.
    public var font: String?

    public init(text: String? = nil, background: String? = nil, font: String? = nil) {
        self.text = text
        self.background = background
        self.font = font
    }

    /// Lit l'attribut `style` d'une balise : `color:…; background-color:…`.
    public init(css: String) {
        for declaration in css.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[1].isEmpty else { continue }
            switch parts[0].lowercased() {
            case "color": text = parts[1]
            case "background-color", "background": background = parts[1]
            case "font-family":
                // Première police de la liste, sans guillemets.
                let family = parts[1].split(separator: ",").first.map(String.init) ?? ""
                let name = family.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
                if !name.isEmpty { font = name }
            default: break
            }
        }
    }

    public var isEmpty: Bool { text == nil && background == nil && font == nil }

    public var css: String {
        [text.map { "color:\($0)" }, background.map { "background-color:\($0)" }, font.map { "font-family:\(Self.quoted($0))" }]
            .compactMap { $0 }
            .joined(separator: ";")
    }

    /// Guillemets simples pour un nom avec des espaces ou des chiffres (« 'Avenir Next' »).
    private static func quoted(_ family: String) -> String {
        let safe = String(family.filter { !"'\"<>;,".contains($0) })
        return safe.allSatisfy { $0.isLetter || $0 == "-" } ? safe : "'\(safe)'"
    }
}

/// Une couleur de la palette, avec sa variante pour le mode sombre.
public struct PaletteColor: Equatable, Sendable, Identifiable {
    public let name: String
    /// Valeur enregistrée dans le texte.
    public let light: String
    /// Variante affichée en mode sombre.
    public let dark: String
    public var id: String { light }
}

public enum ColorPalette {
    public static let text: [PaletteColor] = [
        PaletteColor(name: "Gris", light: "#787774", dark: "#9B9B9B"),
        PaletteColor(name: "Marron", light: "#9F6B53", dark: "#BA856F"),
        PaletteColor(name: "Orange", light: "#D9730D", dark: "#C77D48"),
        PaletteColor(name: "Jaune", light: "#CB912F", dark: "#CA9849"),
        PaletteColor(name: "Vert", light: "#448361", dark: "#529E72"),
        PaletteColor(name: "Bleu", light: "#337EA9", dark: "#5E87C9"),
        PaletteColor(name: "Violet", light: "#9065B0", dark: "#9D68D3"),
        PaletteColor(name: "Rose", light: "#C14C8A", dark: "#D15796"),
        PaletteColor(name: "Rouge", light: "#D44C47", dark: "#DF5452"),
    ]

    public static let background: [PaletteColor] = [
        PaletteColor(name: "Gris", light: "#F1F1EF", dark: "#2F2F2F"),
        PaletteColor(name: "Marron", light: "#F4EEEE", dark: "#4A3228"),
        PaletteColor(name: "Orange", light: "#FBECDD", dark: "#5C3B23"),
        PaletteColor(name: "Jaune", light: "#FBF3DB", dark: "#56452F"),
        PaletteColor(name: "Vert", light: "#EDF3EC", dark: "#243D30"),
        PaletteColor(name: "Bleu", light: "#E7F3F8", dark: "#143A4E"),
        PaletteColor(name: "Violet", light: "#F6F3F9", dark: "#3C2D49"),
        PaletteColor(name: "Rose", light: "#FAF1F5", dark: "#4E2C3C"),
        PaletteColor(name: "Rouge", light: "#FDEBEC", dark: "#522E2A"),
    ]

    /// La couleur de la palette qui correspond à une valeur enregistrée, s'il y en a une.
    public static func lookup(_ value: String) -> PaletteColor? {
        (text + background).first { $0.light.caseInsensitiveCompare(value) == .orderedSame }
    }
}

public enum ColorChange: Equatable, Sendable {
    case text(String?)
    case background(String?)
    case font(String?)
}

public enum ColorMarkup {
    /// `<span style="…">contenu</span>` sur une seule ligne, sans imbrication.
    nonisolated(unsafe) static let spanPattern = try! NSRegularExpression(pattern: #"<span style="([^"<>\n]*)">(.*?)</span>"#)

    /// Change la couleur (du texte ou du fond) ou la police de la sélection.
    ///
    /// Les lignes touchées sont réécrites : les balises existantes sont fusionnées ou coupées
    /// au besoin, pour ne jamais imbriquer deux `<span>`. Renvoie `nil` si rien n'est sélectionné.
    public static func apply(_ change: ColorChange, to text: String, selection: NSRange) -> TextEdit? {
        guard selection.length > 0 else { return nil }
        let ns = text as NSString
        let block = ns.paragraphRange(for: selection)

        // 1. Le bloc « à plat » : chaque unité UTF-16 visible, sa couleur et sa position d'origine.
        var units: [UInt16] = []
        var styles: [ColorStyle] = []
        var origins: [Int] = []
        func appendPlain(_ range: NSRange, style: ColorStyle) {
            guard range.length > 0 else { return }
            let piece = Array(ns.substring(with: range).utf16)
            units += piece
            styles += Array(repeating: style, count: piece.count)
            origins += range.location..<NSMaxRange(range)
        }
        var cursor = block.location
        spanPattern.enumerateMatches(in: text, range: block) { match, _, _ in
            guard let match else { return }
            appendPlain(NSRange(location: cursor, length: match.range.location - cursor), style: ColorStyle())
            appendPlain(match.range(at: 2), style: ColorStyle(css: ns.substring(with: match.range(at: 1))))
            cursor = NSMaxRange(match.range)
        }
        appendPlain(NSRange(location: cursor, length: NSMaxRange(block) - cursor), style: ColorStyle())

        // 2. La sélection en positions « à plat », puis le changement de couleur.
        func plain(_ position: Int) -> Int { origins.firstIndex { $0 >= position } ?? units.count }
        let start = plain(selection.location)
        let end = plain(NSMaxRange(selection))
        guard start < end else { return nil }
        // Seulement le texte : ni les débuts de bloc (`# `, `- `…), ni les barres d'un tableau.
        let targets = stylableRanges(in: ns, selection: selection)
        var changed = false
        for index in start..<end where targets.contains(where: { NSLocationInRange(origins[index], $0) }) {
            changed = true
            switch change {
            case let .font(value): styles[index].font = value
            case let .text(value): styles[index].text = value
            case let .background(value): styles[index].background = value
            }
        }
        guard changed else { return nil }

        // 3. Réécriture : une balise par suite de caractères de même couleur, jamais à travers une ligne.
        var output: [UInt16] = []
        var newStart = 0
        var newEnd = 0
        var index = 0
        while index < units.count {
            let style = styles[index]
            var runEnd = index + 1
            if !style.isEmpty && !isLineBreak(units[index]) {
                while runEnd < units.count, styles[runEnd] == style, !isLineBreak(units[runEnd]) { runEnd += 1 }
                output += Array("<span style=\"\(style.css)\">".utf16)
            }
            for unit in index..<runEnd {
                if unit == start { newStart = output.count }
                output.append(units[unit])
                if unit + 1 == end { newEnd = output.count }
            }
            if !style.isEmpty && !isLineBreak(units[index]) {
                output += Array("</span>".utf16)
            }
            index = runEnd
        }
        let replacement = String(decoding: output, as: UTF16.self)
        return TextEdit(
            range: block,
            replacement: replacement,
            selection: NSRange(location: block.location + newStart, length: newEnd - newStart)
        )
    }

    /// Les parties de la sélection qui peuvent recevoir une balise.
    private static func stylableRanges(in ns: NSString, selection: NSRange) -> [NSRange] {
        let atomic = MarkdownStyle.blocks(in: ns as String).filter(\.isAtomic)
        let portions = InlineFormatting.portions(in: ns, selection: selection)
            .filter { portion in !atomic.contains { NSIntersectionRange($0.range, portion).length > 0 } }
        let cells = atomic
            .filter { $0.kind == .table && NSIntersectionRange($0.range, selection).length > 0 }
            .flatMap { block -> [NSRange] in
                // La deuxième ligne est la séparation `|---|`.
                ns.lines(in: block.range).enumerated().filter { $0.offset != 1 }.flatMap { cellRanges(in: ns, line: $0.element) }
            }
        return portions + cells
    }

    /// Le texte de chaque case non vide d'une ligne de tableau.
    static func cellRanges(in ns: NSString, line: NSRange) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = line.location
        var escaped = false
        func close(at end: Int) {
            var first = start, last = end
            while first < last, [32, 9].contains(ns.character(at: first)) { first += 1 }
            while last > first, [32, 9].contains(ns.character(at: last - 1)) { last -= 1 }
            if last > first { ranges.append(NSRange(location: first, length: last - first)) }
        }
        for index in line.location..<NSMaxRange(line) {
            let unit = ns.character(at: index)
            if escaped {
                escaped = false
            } else if unit == 92 { // barre oblique inverse
                escaped = true
            } else if unit == 124 { // |
                close(at: index)
                start = index + 1
            }
        }
        close(at: NSMaxRange(line))
        return ranges
    }

    /// Couleurs et police au début de la sélection (pour l'état de la barre).
    public static func style(in text: String, at location: Int) -> ColorStyle {
        let ns = text as NSString
        guard location < ns.length else { return ColorStyle() }
        let line = ns.lines(in: NSRange(location: location, length: 0))[0]
        for match in spanPattern.matches(in: text, range: line) where NSLocationInRange(location, match.range) {
            return ColorStyle(css: ns.substring(with: match.range(at: 1)))
        }
        return ColorStyle()
    }

    /// Le texte découpé en morceaux de même style, sans les balises (cases d'un tableau).
    public static func segments(in text: String) -> [(text: String, style: ColorStyle)] {
        let ns = text as NSString
        var segments: [(text: String, style: ColorStyle)] = []
        var cursor = 0
        func add(_ range: NSRange, _ style: ColorStyle) {
            if range.length > 0 { segments.append((ns.substring(with: range), style)) }
        }
        for match in spanPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            add(NSRange(location: cursor, length: match.range.location - cursor), ColorStyle())
            add(match.range(at: 2), ColorStyle(css: ns.substring(with: match.range(at: 1))))
            cursor = NSMaxRange(match.range)
        }
        add(NSRange(location: cursor, length: ns.length - cursor), ColorStyle())
        return segments
    }

    private static func isLineBreak(_ unit: UInt16) -> Bool {
        unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029
    }
}
