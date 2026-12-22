#if os(macOS)
import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Export en PDF (A4), avec la même mise en forme que l'éditeur : polices, couleurs, encadrés,
/// tableaux et images. Les polices sont incluses dans le fichier.
@MainActor
enum PDFExporter {
    struct Failure: LocalizedError {
        var errorDescription: String? { "Le PDF n'a pas pu être créé." }
    }

    private static let paper = NSSize(width: 595, height: 842)
    private static let margin: CGFloat = 50

    /// Un document par élément ; chacun commence sur une nouvelle page.
    static func pdf(of documents: [String]) throws -> Data {
        let files = try documents.map { try renderedFile($0) }
        if files.count == 1 { return files[0] }
        let merged = PDFDocument()
        for data in files {
            guard let part = PDFDocument(data: data) else { throw Failure() }
            for index in 0..<part.pageCount {
                if let page = part.page(at: index) { merged.insert(page, at: merged.pageCount) }
            }
        }
        guard let data = merged.dataRepresentation() else { throw Failure() }
        return data
    }

    private static func renderedFile(_ markdown: String) throws -> Data {
        let width = paper.width - 2 * margin
        let storage = NSTextStorage(string: markdown)
        let layoutManager = CalliopeLayoutManager()
        layoutManager.delegate = HiddenGlyphs.shared
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100), textContainer: container)
        textView.textContainerInset = NSSize(width: 0, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.drawsBackground = false
        // Toujours en clair, même si le Mac est en mode sombre.
        textView.appearance = NSAppearance(named: .aqua)
        MarkdownHighlighter.apply(to: textView)
        layoutManager.ensureLayout(for: container)
        let height = ceil(layoutManager.usedRect(for: container).height) + 20
        textView.setFrameSize(NSSize(width: width, height: height))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Calliope-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo()
        info.paperSize = paper
        info.leftMargin = margin
        info.rightMargin = margin
        info.topMargin = margin
        info.bottomMargin = margin
        info.horizontalPagination = .clip
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL.rawValue] = file
        // L'impression coupe entre deux lignes, jamais au milieu.
        let operation = NSPrintOperation(view: textView, printInfo: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        guard operation.run() else { throw Failure() }
        return try Data(contentsOf: file)
    }

    /// Demande où enregistrer, puis ouvre le PDF. Renvoie `false` si l'utilisateur annule.
    static func save(_ documents: [String], suggestedName: String) throws -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-") + ".pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try pdf(of: documents).write(to: url, options: .atomic)
        NSWorkspace.shared.open(url)
        return true
    }
}

// MARK: - Menu Fichier

private struct ExportPDFKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    /// Export de la version affichée dans la fenêtre active.
    var exportPDF: (() -> Void)? {
        get { self[ExportPDFKey.self] }
        set { self[ExportPDFKey.self] = newValue }
    }
}

struct ExportCommands: Commands {
    @FocusedValue(\.exportPDF) private var export

    var body: some Commands {
        CommandGroup(replacing: .importExport) {
            Button("Exporter en PDF…") { export?() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(export == nil)
        }
    }
}
#endif
