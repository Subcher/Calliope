#if os(macOS)
import SwiftUI
import SwiftData
import Persistence

/// Fenêtre principale : séances | éditeur | assistant.
struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \Seance.updatedAt, order: .reverse) private var seances: [Seance]
    @State private var selection: Seance.ID?
    @State private var showAssistant = true

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Séances") {
                    ForEach(seances) { seance in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(seance.title.isEmpty ? "Sans titre" : seance.title)
                            Text(seance.updatedAt, format: .dateTime.day().month().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(seance.id)
                        .contextMenu {
                            Button("Supprimer", role: .destructive) { delete(seance) }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            .toolbar {
                Button(action: add) {
                    Label("Nouvelle séance", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        } detail: {
            Group {
                if let seance = seances.first(where: { $0.id == selection }) {
                    SeanceEditor(seance: seance)
                        .id(seance.id)
                } else {
                    ContentUnavailableView {
                        Label("Aucune séance sélectionnée", systemImage: "paintpalette")
                    } description: {
                        Text("Créez une séance avec ⌘N, puis écrivez ou dictez vos notes.")
                    }
                }
            }
            .inspector(isPresented: $showAssistant) {
                AssistantPanel()
                    .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
            }
            .toolbar {
                ToolbarItemGroup {
                    DictationButton()
                    Button {
                        showAssistant.toggle()
                    } label: {
                        Label("Assistant", systemImage: "sparkles")
                    }
                    .help("Afficher ou masquer l'assistant")
                }
            }
        }
        .onAppear {
            if selection == nil { selection = seances.first?.id }
        }
    }

    private func add() {
        let seance = Seance(title: "Nouvelle séance")
        context.insert(seance)
        selection = seance.id
    }

    private func delete(_ seance: Seance) {
        if selection == seance.id { selection = nil }
        context.delete(seance)
    }
}

/// Titre + texte de la séance, avec le bandeau d'autorisation si nécessaire.
struct SeanceEditor: View {
    @Environment(AppModel.self) private var app
    @Bindable var seance: Seance

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if app.settings.dictationHotkeyEnabled && !app.accessibilityTrusted {
                AccessibilityBanner()
            }
            TextField("Titre de la séance", text: $seance.title)
                .textFieldStyle(.plain)
                .font(EditorFont.swiftUIFont(size: 17, bold: true, choice: app.settings.editorFont))
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 4)
            MarkdownEditor(text: contentBinding, proxy: app.editor)
                .overlay { FormatToolbarOverlay(editor: app.editor) }
                .overlay { SlashMenuOverlay(editor: app.editor) }
                .sheet(item: tableBinding) { request in
                    TableEditorView(
                        request: request,
                        onSave: { app.editor.saveTable(request, as: $0) },
                        onDelete: { app.editor.deleteTable(request) },
                        onCancel: { app.editor.tableEditing = nil }
                    )
                }
        }
    }

    private var tableBinding: Binding<TableEditRequest?> {
        Binding(
            get: { app.editor.tableEditing },
            set: { app.editor.tableEditing = $0 }
        )
    }

    private var contentBinding: Binding<String> {
        Binding(
            get: { seance.content },
            set: { newValue in
                guard newValue != seance.content else { return }
                seance.content = newValue
                seance.updatedAt = Date()
            }
        )
    }
}

struct AccessibilityBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack {
            Image(systemName: "hand.raised")
            VStack(alignment: .leading, spacing: 2) {
                Text("Pour dicter partout avec fn et coller le texte dans les autres apps, autorisez Calliope dans Réglages Système › Confidentialité et sécurité › Accessibilité.")
                Text("Cliquez « Autoriser… », puis cochez Calliope dans la liste. Si ce bandeau reste affiché, quittez et relancez Calliope.")
                    .foregroundStyle(.secondary)
            }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Autoriser…") { app.requestAccessibility() }
        }
        .padding(10)
        .background(.yellow.opacity(0.15))
    }
}

/// Bouton micro de la barre d'outils.
struct DictationButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let dictation = app.dictation
        Button {
            app.editor.focus()
            dictation.toggle()
        } label: {
            switch dictation.phase {
            case .idle:
                Label("Dicter", systemImage: "mic")
            case .listening:
                Label("Arrêter la dictée", systemImage: "mic.fill").foregroundStyle(.red)
            case .transcribing:
                Label("Transcription…", systemImage: "waveform")
            }
        }
        .help(helpText(dictation))
        .disabled(dictation.phase == .transcribing)
    }

    private func helpText(_ dictation: DictationController) -> String {
        if let problem = dictation.modelProblem { return "Dictée indisponible : \(problem)" }
        if !dictation.modelReady { return "Le modèle de dictée se prépare (environ 15 s au lancement)." }
        return "Dicter / arrêter (⇧⌘D). Partout dans macOS : un appui sur fn pour lancer, un autre pour arrêter."
    }
}
#endif
