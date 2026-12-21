import Foundation

/// Couleurs du texte et du fond, façon Notion.
///
/// Le Markdown n'a pas de couleurs : on utilise une balise HTML, que la plupart des logiciels
/// Markdown (et l'export PDF) affichent en couleur :
/// `<span style="color:#D44C47;background-color:#FBF3DB">texte</span>`.
/// Dans l'éditeur, ces balises sont toujours cachées. Elles ne traversent jamais une fin de ligne.
public struct ColorStyle: Equatable, Hashable, Sendable {
    /// Couleur du texte (« #RRGGBB »), ou `nil` pour la couleur par défaut.
    public var text: String?
    /// Couleur du fond, ou `nil` pour aucun fond.
    public var background: String?

    public init(text: String? = nil, background: String? = nil) {
        self.text = text
        self.background = background
    }

    /// Lit l'attribut `style` d'une balise : `color:…; background-color:…`.
    public init(css: String) {
        for declaration in css.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[1].isEmpty else { continue }
            switch parts[0].lowercased() {
            case "color": text = parts[1]
            case "background-color", "background": background = parts[1]
            default: break
            }
        }
    }

    public var isEmpty: Bool { text == nil && background == nil }

    public var css: String {
        [text.map { "color:\($0)" }, background.map { "background-color:\($0)" }]
            .compactMap { $0 }
            .joined(separator: ";")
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
}

public enum ColorMarkup {
    /// `<span style="…">contenu</span>` sur une seule ligne, sans imbrication.
    nonisolated(unsafe) static let spanPattern = try! NSRegularExpression(pattern: #"<span style="([^"<>\n]*)">(.*?)</span>"#)

    /// Change la couleur (du texte ou du fond) de la sélection.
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
        for index in start..<end where !isLineBreak(units[index]) {
            switch change {
            case let .text(value): styles[index].text = value
            case let .background(value): styles[index].background = value
            }
        }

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

    private static func isLineBreak(_ unit: UInt16) -> Bool {
        unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029
    }
}
