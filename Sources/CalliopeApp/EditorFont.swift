#if os(macOS)
import AppKit

/// Polices que l'on peut donner à un passage. Le choix est enregistré dans le texte
/// (`<span style="font-family:…">`, voir `ColorMarkup`) ; le reste garde la police du système.
enum EditorFont {
    static let system = "system"
    static let serif = "ui-serif"
    static let rounded = "ui-rounded"
    /// Livrée avec Calliope (dossier `Fonts`), conçue pour les lecteurs dyslexiques.
    static let dyslexic = "OpenDyslexic"

    struct Choice: Identifiable, Hashable {
        let id: String
        let title: String
    }

    /// Les polices proposées en premier ; celles absentes de ce Mac sont retirées.
    @MainActor static let suggestions: [Choice] = {
        let installed = Set(NSFontManager.shared.availableFontFamilies)
        let families = ["Avenir Next", "Helvetica Neue", "Verdana", "Georgia", "Palatino", "Times New Roman", "Comic Sans MS"]
        return [
            Choice(id: system, title: "Système (San Francisco)"),
            Choice(id: dyslexic, title: "OpenDyslexic (dyslexie)"),
            Choice(id: rounded, title: "Arrondie (SF Rounded)"),
            Choice(id: serif, title: "Avec empattements (New York)"),
        ] + families.filter(installed.contains).map { Choice(id: $0, title: $0) }
    }()

    /// Toutes les autres polices installées qui savent écrire le français.
    @MainActor static let others: [Choice] = {
        let known = Set(suggestions.map(\.id))
        return NSFontManager.shared.availableFontFamilies
            .filter { family in
                guard !family.hasPrefix("."), !known.contains(family),
                      let font = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: family]), size: 12)
                else { return false }
                return "aéèçœ".unicodeScalars.allSatisfy { font.coveredCharacterSet.contains($0) }
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { Choice(id: $0, title: $0) }
    }()

    /// Rend les polices de Calliope utilisables par l'app (sans les installer dans macOS).
    static func registerBundledFonts(sourceFile: String = #filePath) {
        var directories: [URL] = []
        if let resources = Bundle.main.resourceURL {
            directories.append(resources.appendingPathComponent("Fonts", isDirectory: true))
        }
        // Avec `swift run` : Sources/CalliopeApp/EditorFont.swift → racine du dépôt.
        directories.append(
            URL(fileURLWithPath: sourceFile)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Fonts", isDirectory: true)
        )
        for directory in directories {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            let fonts = files.filter { $0.pathExtension.lowercased() == "otf" }
            guard !fonts.isEmpty else { continue }
            for font in fonts { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
            return
        }
        NSLog("Calliope : dossier Fonts introuvable, OpenDyslexic n'est pas disponible.")
    }

    // MARK: Polices prêtes à l'emploi

    private static var cache: [String: NSFont] = [:]

    static func font(size: CGFloat, bold: Bool = false, choice: String = system) -> NSFont {
        let key = "\(choice)|\(size)|\(bold)"
        if let font = cache[key] { return font }
        let font = makeFont(size: size, bold: bold, choice: choice)
        cache[key] = font
        return font
    }

    /// Nom affiché d'une police enregistrée dans le texte (`nil` = celle du système).
    @MainActor static func title(_ id: String?) -> String {
        guard let id else { return "Police" }
        return suggestions.first { $0.id == id }?.title ?? id
    }

    /// `font` dans une autre police, avec la même taille et les mêmes styles.
    static func changing(_ font: NSFont, to choice: String) -> NSFont {
        let traits = font.fontDescriptor.symbolicTraits
        let changed = Self.font(size: font.pointSize, bold: traits.contains(.bold), choice: choice)
        // L'italique des citations gêne la lecture des personnes dyslexiques : pas avec leur police.
        return traits.contains(.italic) && choice != dyslexic ? adding(.italic, to: changed) : changed
    }

    private static func makeFont(size: CGFloat, bold: Bool, choice: String) -> NSFont {
        let system = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        switch choice {
        case Self.system:
            return system
        case serif, rounded:
            let design: NSFontDescriptor.SystemDesign = choice == serif ? .serif : .rounded
            guard let descriptor = system.fontDescriptor.withDesign(design) else { return system }
            return NSFont(descriptor: descriptor, size: size) ?? system
        case dyslexic:
            return NSFont(name: dyslexicName(bold: bold, italic: false), size: size) ?? system
        default:
            let family = NSFontDescriptor(fontAttributes: [.family: choice])
            guard let regular = NSFont(descriptor: family, size: size), regular.familyName == choice else { return system }
            return bold ? adding(.bold, to: regular) : regular
        }
    }

    /// La police en gras ou en italique ; inchangée si la famille n'a pas ce style.
    static func adding(_ trait: NSFontDescriptor.SymbolicTraits, to font: NSFont) -> NSFont {
        // Les fichiers d'OpenDyslexic ne déclarent pas tous leur style : on passe par leur nom.
        if font.fontName.hasPrefix(dyslexic) {
            let bold = trait.contains(.bold) || font.fontName.contains("Bold")
            let italic = trait.contains(.italic) || font.fontName.contains("Italic")
            return NSFont(name: dyslexicName(bold: bold, italic: italic), size: font.pointSize) ?? font
        }
        let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait))
        guard let styled = NSFont(descriptor: descriptor, size: font.pointSize), styled.familyName == font.familyName else { return font }
        return styled
    }

    private static func dyslexicName(bold: Bool, italic: Bool) -> String {
        let style = switch (bold, italic) {
        case (false, false): "Regular"
        case (true, false): "Bold"
        case (false, true): "Italic"
        case (true, true): "BoldItalic"
        }
        return "\(dyslexic)-\(style)"
    }
}
#endif
