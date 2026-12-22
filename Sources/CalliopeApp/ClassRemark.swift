#if os(macOS)
import AppKit
import ApplicationServices
import Observation
import SwiftUI
import AppLogic

/// Lit le texte de la page web affichée, par l'accessibilité (sans rien modifier).
enum PageReader {
    /// Peut prendre quelques secondes sur une longue page : à appeler hors du thread principal.
    static func remarks(in processID: pid_t) async -> [DetectedRemark] {
        for attempt in 0..<2 {
            // Safari ne prépare l'accessibilité d'une page qu'à la première demande.
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            let found = read(processID)
            if !found.isEmpty { return found }
        }
        return []
    }

    private static func read(_ processID: pid_t) -> [DetectedRemark] {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, 2)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let window = focused, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return [] }
        let deadline = Date().addingTimeInterval(20)
        guard let page = webArea(in: window as! AXUIElement, depth: 0, deadline: deadline) else { return [] }
        return PageRemarks.extract(from: node(page, depth: 0, deadline: deadline))
    }

    private static func webArea(in element: AXUIElement, depth: Int, deadline: Date) -> AXUIElement? {
        let info = attributes(of: element)
        if info.role == "AXWebArea" { return element }
        guard depth < 25, Date() < deadline else { return nil }
        for child in info.children {
            if let found = webArea(in: child, depth: depth + 1, deadline: deadline) { return found }
        }
        return nil
    }

    private static func node(_ element: AXUIElement, depth: Int, deadline: Date) -> PageNode {
        let info = attributes(of: element)
        switch info.role {
        case kAXStaticTextRole:
            return PageNode(.text, info.value)
        case kAXTextAreaRole, kAXTextFieldRole:
            // Jamais les mots de passe.
            return PageNode(.field, info.subrole == kAXSecureTextFieldSubrole ? "" : info.value)
        case kAXButtonRole, kAXPopUpButtonRole, kAXMenuRole, kAXMenuBarRole, kAXCheckBoxRole, kAXRadioButtonRole,
             kAXComboBoxRole, "AXLink", "AXHeading":
            return PageNode(.control)
        case kAXColumnRole:
            // Les colonnes d'un tableau répètent les cases de ses lignes.
            return PageNode(.control)
        default:
            guard depth < 120, Date() < deadline else { return PageNode(.container) }
            return PageNode(.container, "", info.children.map { node($0, depth: depth + 1, deadline: deadline) })
        }
    }

    /// Plusieurs attributs en un seul échange avec Safari : bien plus rapide sur une grande page.
    private static func attributes(of element: AXUIElement) -> (role: String, subrole: String, value: String, children: [AXUIElement]) {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXChildrenAttribute]
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(), &result) == .success,
              let values = result as? [AnyObject], values.count == names.count
        else { return ("", "", "", []) }
        return (
            values[0] as? String ?? "", values[1] as? String ?? "", values[2] as? String ?? "",
            values[3] as? [AXUIElement] ?? []
        )
    }
}

/// Appréciation de la classe : remarques lues dans la page, puis proposition de l'IA.
@MainActor
@Observable
final class ClassRemarkModel {
    struct Item: Identifiable {
        let id = UUID()
        let remark: DetectedRemark
        var isIncluded: Bool
    }

    var items: [Item] = []
    private(set) var isReading = false
    /// Navigateur où se trouve la page.
    @ObservationIgnored private(set) var browser: NSRunningApplication?
    @ObservationIgnored private var reading: Task<Void, Never>?
    let writer = RemarkRewriter()

    var included: [String] { items.filter(\.isIncluded).map(\.remark.text) }
    var canGenerate: Bool { !included.isEmpty && !isReading && !writer.isRunning }

    func reset(browser: NSRunningApplication? = nil) {
        reading?.cancel()
        reading = nil
        isReading = false
        self.browser = browser
        items = []
        writer.reset(original: "")
    }

    /// Lit la page et ajoute les remarques qui ne sont pas encore dans la liste.
    func readPage() {
        guard let browser, !isReading else { return }
        isReading = true
        writer.notice = nil
        let processID = browser.processIdentifier
        reading = Task { [weak self] in
            let found = await Task.detached { await PageReader.remarks(in: processID) }.value
            guard let self, !Task.isCancelled else { return }
            self.isReading = false
            let new = PageRemarks.additions(found, to: self.items.map(\.remark))
            self.items += new.map { Item(remark: $0, isIncluded: $0.isLikely) }
            if found.isEmpty {
                self.writer.notice = "Aucune remarque trouvée. Affichez la page des remarques dans Safari et relisez-la, ou copiez les remarques puis cliquez sur « Coller »."
            } else if new.isEmpty {
                self.writer.notice = "Aucune nouvelle remarque sur la page."
            }
        }
    }

    /// Secours si la page est illisible : une remarque par ligne dans le presse-papiers.
    func paste() {
        let lines = (NSPasteboard.general.string(forType: .string) ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        items += lines.map { Item(remark: DetectedRemark(text: $0), isIncluded: true) }
        writer.notice = lines.isEmpty ? "Le presse-papiers ne contient pas de texte." : nil
    }

    func setAll(_ included: Bool) {
        for index in items.indices { items[index].isIncluded = included }
    }
}

struct ClassRemarkView: View {
    @Bindable var model: ClassRemarkModel
    let onGenerate: () -> Void
    let onInsert: () -> Void

    var body: some View {
        @Bindable var writer = model.writer
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Remarques des élèves").font(.headline)
                if model.isReading {
                    ProgressView().controlSize(.small)
                    Text("Lecture de la page…").foregroundStyle(.secondary)
                } else {
                    Text("\(model.included.count) sur \(model.items.count)").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Tout") { model.setAll(true) }.help("Cocher toutes les remarques")
                Button("Aucune") { model.setAll(false) }.help("Décocher toutes les remarques")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach($model.items) { $item in
                        Toggle(isOn: $item.isIncluded) {
                            VStack(alignment: .leading, spacing: 1) {
                                if !item.remark.label.isEmpty {
                                    Text(item.remark.label).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(item.remark.text).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
            }
            .frame(minHeight: 160)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Button("Relire la page") { model.readPage() }
                    .disabled(model.isReading || model.browser == nil)
                    .help("Ajoute les remarques qui manquent, par exemple après avoir fait défiler la page")
                Button("Coller") { model.paste() }
                    .help("Ajoute les remarques copiées, une par ligne")
                Text("Il en manque ? Faites défiler la page, puis relisez-la.").font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                TextField("Demande facultative : plus encourageant, plus court…", text: $writer.instruction)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onGenerate)
                if writer.isRunning {
                    Button("Arrêter") { writer.stop() }
                } else {
                    Button(writer.proposal.isEmpty ? "Rédiger" : "Autre version", action: onGenerate)
                        .disabled(!model.canGenerate)
                }
            }

            HStack {
                Text("Appréciation de la classe").font(.headline)
                if writer.isRunning {
                    ProgressView().controlSize(.small)
                    Text(writer.phase == .waiting ? "Lecture des remarques par l'IA…" : "Rédaction…").foregroundStyle(.secondary)
                }
                Spacer()
                if !writer.proposal.isEmpty {
                    Text("\(writer.proposal.count) caractères").font(.caption).foregroundStyle(.secondary)
                }
            }
            TextEditor(text: $writer.proposal)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
                .disabled(writer.phase != .done)
                .frame(minHeight: 90, maxHeight: 160)

            if let notice = writer.notice {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Cliquez dans la case de la classe, puis sur « Insérer ».").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copier") { PasteInserter.copy(writer.proposal) }
                    .disabled(!writer.canReplace)
                Button("Insérer", action: onInsert)
                    .buttonStyle(.borderedProminent)
                    .disabled(!writer.canReplace)
                    .help("Écrire l'appréciation dans la case où se trouve le curseur")
            }
        }
        .padding(16)
        .frame(minWidth: 540, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
    }
}
#endif
