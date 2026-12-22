#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import AppLogic
import CalliopeCore

extension NSAttributedString.Key {
    /// Ce que le layout manager dessine en plus du texte (`BlockDecoration`).
    static let calliopeDecoration = NSAttributedString.Key("CalliopeDecoration")
    /// Bloc d'un seul tenant (tableau, image, séparateur) : `NSValue` de sa plage.
    static let calliopeAtomic = NSAttributedString.Key("CalliopeAtomic")
}

/// Décor d'un bloc : encadré, barre de citation, case à cocher, séparateur, tableau, image.
final class BlockDecoration: NSObject {
    enum Kind {
        case callout(CalloutKind)
        case quote
        case checkbox(checked: Bool)
        case divider
        case table(TableLayout)
        case image(NSImage?, path: String, size: CGSize)
    }

    let kind: Kind
    /// Pour un bloc d'un seul tenant : sa plage, pour le montrer sélectionné.
    let blockRange: NSRange?

    init(_ kind: Kind, blockRange: NSRange? = nil) {
        self.kind = kind
        self.blockRange = blockRange
    }

    /// Marge au-dessus et au-dessous d'un tableau ou d'une image.
    static let blockMargin: CGFloat = 8
}

// MARK: - Dessin

/// Dessine les décors sous le texte (TextKit 1).
final class CalliopeLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length > 0 else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let whole = NSRange(location: 0, length: storage.length)
        let selection = MainActor.assumeIsolated { firstTextView?.selectedRange() } ?? NSRange(location: NSNotFound, length: 0)
        var drawn = Set<ObjectIdentifier>()
        storage.enumerateAttribute(.calliopeDecoration, in: characters, options: []) { value, range, _ in
            guard let decoration = value as? BlockDecoration, drawn.insert(ObjectIdentifier(decoration)).inserted else { return }
            var full = NSRange()
            _ = storage.attribute(.calliopeDecoration, at: range.location, longestEffectiveRange: &full, in: whole)
            draw(decoration, characters: full, origin: origin, selected: decoration.blockRange == selection)
        }
    }

    private var padding: CGFloat { textContainers.first?.lineFragmentPadding ?? 5 }

    /// Rectangle des lignes d'une plage (toute la largeur), en coordonnées de la vue.
    private func linesRect(_ characters: NSRange, origin: NSPoint) -> NSRect {
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        var rect = NSRect.null
        enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, _, _ in rect = rect.union(fragment) }
        return rect.isNull ? .zero : rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// Hauteur occupée par le texte d'un bloc, sans les espaces autour des paragraphes (TextKit les
    /// compte dans les lignes, sauf en haut du document), et ligne de base de la première ligne.
    private func textExtent(_ characters: NSRange, origin: NSPoint) -> (top: CGFloat, bottom: CGFloat, firstBaseline: CGFloat)? {
        guard let storage = textStorage else { return nil }
        let ns = storage.string as NSString
        func isLaidOut(_ index: Int) -> Bool {
            storage.attribute(.markdownHidden, at: index, effectiveRange: nil) == nil && ns.character(at: index) != 0x0A
        }
        let indexes = characters.location..<NSMaxRange(characters)
        guard let first = indexes.first(where: isLaidOut), let last = indexes.last(where: isLaidOut) else { return nil }
        func baseline(_ index: Int) -> CGFloat {
            let glyph = glyphIndexForCharacter(at: index)
            return lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + location(forGlyphAt: glyph).y + origin.y
        }
        let font = MarkdownHighlighter.baseFont
        let firstBaseline = baseline(first)
        return (firstBaseline - font.ascender, baseline(last) - font.descender, firstBaseline)
    }

    private func firstLineRect(_ characters: NSRange, origin: NSPoint) -> NSRect {
        let glyph = glyphIndexForCharacter(at: characters.location)
        return lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
    }

    private func draw(_ decoration: BlockDecoration, characters: NSRange, origin: NSPoint, selected: Bool) {
        switch decoration.kind {
        case let .callout(kind):
            let rect = linesRect(characters, origin: origin)
            guard let text = textExtent(characters, origin: origin) else { return }
            let top = text.top - CalloutStyle.padding
            let box = NSRect(x: rect.minX + padding, y: top, width: rect.width - 2 * padding, height: text.bottom + CalloutStyle.padding - top)
            CalloutStyle.background(kind).setFill()
            NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
            let icon = NSAttributedString(string: kind.emoji, attributes: [.font: NSFont.systemFont(ofSize: 15)])
            // Centré sur les lettres de la première ligne, quelle que soit la police.
            let middle = text.firstBaseline - MarkdownHighlighter.baseFont.capHeight / 2
            icon.draw(at: NSPoint(x: box.minX + 10, y: middle - icon.size().height / 2))

        case .quote:
            let rect = linesRect(characters, origin: origin)
            guard let text = textExtent(characters, origin: origin) else { return }
            let bar = NSRect(x: rect.minX + padding, y: text.top - 3, width: QuoteStyle.barWidth, height: text.bottom - text.top + 6)
            QuoteStyle.bar.setFill()
            NSBezierPath(roundedRect: bar, xRadius: QuoteStyle.barWidth / 2, yRadius: QuoteStyle.barWidth / 2).fill()

        case let .checkbox(checked):
            let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
            guard let container = textContainers.first else { return }
            let area = boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            let side: CGFloat = 14
            let box = NSRect(x: area.minX + 1, y: area.minY + (area.height - 3 - side) / 2, width: side, height: side)
            CheckboxStyle.draw(in: box, checked: checked)

        case .divider:
            let rect = firstLineRect(characters, origin: origin)
            NSColor.separatorColor.setFill()
            NSRect(x: rect.minX + padding, y: rect.midY - 0.5, width: rect.width - 2 * padding, height: 1).fill()

        case let .table(layout):
            let line = firstLineRect(characters, origin: origin)
            let rect = NSRect(x: line.minX + padding, y: line.minY + BlockDecoration.blockMargin, width: layout.width, height: layout.height)
            layout.draw(in: rect)
            if selected { SelectionStyle.draw(around: rect) }

        case let .image(image, path, size):
            let line = firstLineRect(characters, origin: origin)
            let rect = NSRect(x: line.minX + padding, y: line.minY + BlockDecoration.blockMargin, width: size.width, height: size.height)
            if let image {
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                NSColor.quaternaryLabelColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
                let message = NSAttributedString(string: "Image introuvable : \(path)", attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
                ])
                message.draw(in: rect.insetBy(dx: 12, dy: 12))
            }
            if selected { SelectionStyle.draw(around: rect) }
        }
    }
}

/// Citation : barre grise, texte un peu plus clair que le texte normal.
enum QuoteStyle {
    static let indent: CGFloat = 20
    static let barWidth: CGFloat = 5
    static let bar = NSColor.systemGray
    static let text = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0.80, alpha: 1) : NSColor(white: 0.27, alpha: 1)
    }
}

enum CalloutStyle {
    /// Marge entre le texte et le bord de l'encadré, en haut et en bas.
    static let padding: CGFloat = 9

    static func background(_ kind: CalloutKind) -> NSColor {
        let (light, dark): (String, String) = switch kind {
        case .note: ("#F1F1EF", "#2F2F2F")
        case .important: ("#E7F3F8", "#1D2C35")
        case .warning: ("#FBECDD", "#3A2A1D")
        case .tip: ("#EDF3EC", "#1F2D23")
        }
        let lightColor = NSColor(hex: light) ?? .controlBackgroundColor
        let darkColor = NSColor(hex: dark) ?? .controlBackgroundColor
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        }
    }
}

enum CheckboxStyle {
    static func draw(in box: NSRect, checked: Bool) {
        let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        if checked {
            NSColor.controlAccentColor.setFill()
            path.fill()
            let check = NSBezierPath()
            check.move(to: NSPoint(x: box.minX + 3.5, y: box.midY))
            check.line(to: NSPoint(x: box.minX + 6, y: box.maxY - 3.5))
            check.line(to: NSPoint(x: box.maxX - 3, y: box.minY + 3.5))
            check.lineWidth = 1.8
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            path.lineWidth = 1.2
            NSColor.secondaryLabelColor.setStroke()
            path.stroke()
        }
    }
}

enum SelectionStyle {
    static func draw(around rect: NSRect) {
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: -3, dy: -3), xRadius: 5, yRadius: 5)
        path.lineWidth = 2
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}

// MARK: - Tableau

/// Mise en page d'un tableau : largeur des colonnes, hauteur des lignes (texte replié).
struct TableLayout {
    let table: MarkdownTable
    let columnWidths: [CGFloat]
    /// En-tête puis lignes.
    let rowHeights: [CGFloat]

    static let padding: CGFloat = 6
    static var font: NSFont { EditorFont.font(size: 13) }
    static var headerFont: NSFont { EditorFont.font(size: 13, bold: true) }

    var width: CGFloat { columnWidths.reduce(0, +) }
    var height: CGFloat { rowHeights.reduce(0, +) }
    private var allRows: [[String]] { [table.header] + table.rows }

    init(table: MarkdownTable, maxWidth: CGFloat) {
        self.table = table
        let rows = [table.header] + table.rows
        var widths = (0..<table.columnCount).map { column in
            let natural = rows.enumerated().map { index, row in
                Self.size(row[column], header: index == 0, width: .greatestFiniteMagnitude).width
            }.max() ?? 0
            return min(max(natural + 2 * Self.padding + 2, 70), 320)
        }
        let total = widths.reduce(0, +)
        if total > maxWidth, total > 0 {
            widths = widths.map { max(40, $0 * maxWidth / total) }
        }
        columnWidths = widths
        let lineHeight = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        rowHeights = rows.enumerated().map { index, row in
            let tallest = row.enumerated().map { column, cell in
                Self.size(cell, header: index == 0, width: widths[column] - 2 * Self.padding).height
            }.max() ?? 0
            return ceil(max(tallest, lineHeight)) + 2 * Self.padding
        }
    }

    func draw(in rect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        rect.fill()
        // En-tête sur fond gris.
        NSColor.quaternaryLabelColor.withAlphaComponent(0.25).setFill()
        NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rowHeights[0]).fill()

        var y = rect.minY
        for (index, row) in allRows.enumerated() {
            var x = rect.minX
            for (column, cell) in row.enumerated() {
                let cellRect = NSRect(x: x, y: y, width: columnWidths[column], height: rowHeights[index])
                Self.attributed(cell, header: index == 0)
                    .draw(with: cellRect.insetBy(dx: Self.padding, dy: Self.padding), options: [.usesLineFragmentOrigin, .usesFontLeading])
                x += columnWidths[column]
            }
            y += rowHeights[index]
        }

        // Quadrillage.
        NSColor.separatorColor.setStroke()
        let grid = NSBezierPath()
        grid.lineWidth = 1
        var rowEdges = [rect.minY]
        for height in rowHeights { rowEdges.append(rowEdges.last! + height) }
        for edge in rowEdges {
            let lineY = min(max(edge, rect.minY + 0.5), rect.maxY - 0.5)
            grid.move(to: NSPoint(x: rect.minX, y: lineY))
            grid.line(to: NSPoint(x: rect.maxX, y: lineY))
        }
        var columnEdges = [rect.minX]
        for width in columnWidths { columnEdges.append(columnEdges.last! + width) }
        for edge in columnEdges {
            let lineX = min(max(edge, rect.minX + 0.5), rect.maxX - 0.5)
            grid.move(to: NSPoint(x: lineX, y: rect.minY))
            grid.line(to: NSPoint(x: lineX, y: rect.maxY))
        }
        grid.stroke()
    }

    /// Le texte d'une case : couleurs et police, sans les marqueurs Markdown les plus courants.
    static func attributed(_ cell: String, header: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for segment in ColorMarkup.segments(in: cell) {
            // Les modèles d'IA passent à la ligne dans une case avec <br>.
            var text = segment.text.replacingOccurrences(of: "<br[ ]*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            for marker in ["**", "__", "~~", "`"] { text = text.replacingOccurrences(of: marker, with: "") }
            let base = header ? headerFont : font
            var attributes: [NSAttributedString.Key: Any] = [
                .font: segment.style.font.map { EditorFont.changing(base, to: $0) } ?? base,
                .foregroundColor: segment.style.text.flatMap { MarkdownHighlighter.color($0, background: false) } ?? NSColor.textColor,
            ]
            if let background = segment.style.background.flatMap({ MarkdownHighlighter.color($0, background: true) }) {
                attributes[.backgroundColor] = background
            }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
        return result
    }

    private static func size(_ cell: String, header: Bool, width: CGFloat) -> CGSize {
        attributed(cell, header: header)
            .boundingRect(with: NSSize(width: max(width, 1), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
            .size
    }
}

// MARK: - Images

/// Images des séances, copiées dans `~/Library/Application Support/Calliope/Images`.
enum ImageStore {
    private static let cache = NSCache<NSString, NSImage>()

    /// Copie le fichier et renvoie le chemin à écrire dans le Markdown (`Images/…`).
    static func importFile(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        return try importData(data, fileExtension: ext)
    }

    static func importData(_ data: Data, fileExtension: String) throws -> String {
        let directory = AppPaths.standard.imagesDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString.lowercased() + "." + fileExtension
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        return "Images/" + name
    }

    /// Fichier d'une image : chemin relatif au dossier de Calliope, chemin absolu ou `file://`.
    /// Pas d'image en ligne : Calliope ne télécharge rien.
    static func url(for path: String) -> URL? {
        let decoded = path.removingPercentEncoding ?? path
        if decoded.hasPrefix("file://") { return URL(string: path) }
        if decoded.hasPrefix("/") { return URL(fileURLWithPath: decoded) }
        if decoded.hasPrefix("~/") { return URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath) }
        if decoded.contains("://") { return nil }
        return AppPaths.standard.root.appendingPathComponent(decoded)
    }

    static func image(for path: String) -> NSImage? {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        guard let url = url(for: path), let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }

    /// Taille affichée : toute la largeur au plus, 420 points de haut au plus.
    static func displaySize(of image: NSImage?, maxWidth: CGFloat) -> CGSize {
        guard let image, image.size.width > 0, image.size.height > 0 else { return CGSize(width: min(maxWidth, 320), height: 60) }
        var size = image.size
        if size.width > maxWidth { size = CGSize(width: maxWidth, height: size.height * maxWidth / size.width) }
        if size.height > 420 { size = CGSize(width: size.width * 420 / size.height, height: 420) }
        return CGSize(width: floor(size.width), height: floor(size.height))
    }

    /// Texte de remplacement : le nom du fichier, sans ce qui casserait le Markdown.
    static func altText(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
    }
}

// MARK: - Vue texte

/// `NSTextView` qui sait cocher les tâches, sélectionner un tableau ou une image d'un clic,
/// ouvrir un tableau d'un double-clic, et recevoir des images (collage, glisser-déposer).
final class CalliopeTextView: NSTextView {
    var onToggleTask: ((Int) -> Void)?
    var onOpenTable: ((NSRange) -> Void)?
    var onImportImages: (([URL]) -> Bool)?
    var onImportImageData: ((Data, String) -> Bool)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if handleBlockClick(at: point, clickCount: event.clickCount) { return }
        super.mouseDown(with: event)
    }

    private func handleBlockClick(at point: NSPoint, clickCount: Int) -> Bool {
        guard let layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return false }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: container)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return false }

        // Bloc d'un seul tenant : un clic le sélectionne, un double-clic ouvre le tableau.
        if let value = storage.attribute(.calliopeAtomic, at: index, effectiveRange: nil) as? NSValue,
           layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(local) {
            let block = value.rangeValue
            window?.makeFirstResponder(self)
            setSelectedRange(block)
            needsDisplay = true
            if clickCount >= 2, let first = storage.attribute(.calliopeDecoration, at: block.location, effectiveRange: nil) as? BlockDecoration,
               case .table = first.kind {
                onOpenTable?(block)
            }
            return true
        }

        // Case à cocher.
        var box = NSRange()
        if let decoration = storage.attribute(.calliopeDecoration, at: index, effectiveRange: &box) as? BlockDecoration,
           case .checkbox = decoration.kind {
            let glyphs = layoutManager.glyphRange(forCharacterRange: box, actualCharacterRange: nil)
            let area = layoutManager.boundingRect(forGlyphRange: glyphs, in: container).insetBy(dx: -3, dy: 0)
            if area.contains(local) {
                onToggleTask?(box.location)
                return true
            }
        }
        return false
    }

    // MARK: Images

    private static let imageTypes = [UTType.image.identifier]

    private func imageFileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: Self.imageTypes,
        ]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let urls = imageFileURLs(on: pasteboard)
        if !urls.isEmpty, onImportImages?(urls) == true { return }
        // Une image copiée (capture d'écran, navigateur…), sans texte à coller.
        if pasteboard.string(forType: .string) == nil {
            if let png = pasteboard.data(forType: .png), onImportImageData?(png, "png") == true { return }
            if let tiff = pasteboard.data(forType: .tiff),
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
               onImportImageData?(png, "png") == true {
                return
            }
        }
        super.paste(sender)
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL]
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = imageFileURLs(on: sender.draggingPasteboard)
        if !urls.isEmpty {
            let point = convert(sender.draggingLocation, from: nil)
            setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
            if onImportImages?(urls) == true { return true }
        }
        return super.performDragOperation(sender)
    }
}
#endif
