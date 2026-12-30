#if os(macOS)
import SwiftUI
import SwiftData
import LevelService
import LLMService
import Persistence

/// Fenêtre principale : séquences et séances | éditeur | assistant.
struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \SequenceCours.createdAt, order: .reverse) private var sequences: [SequenceCours]
    @Query(sort: \Seance.updatedAt, order: .reverse) private var seances: [Seance]
    @Query(sort: [SortDescriptor(\GroupeNiveau.sortIndex), SortDescriptor(\GroupeNiveau.createdAt)]) private var groups: [GroupeNiveau]
    /// Séance ou séquence choisie dans la barre latérale.
    @State private var selection: UUID?
    @State private var expanded: Set<UUID> = []
    /// Version affichée : `nil` = original, sinon identifiant du groupe.
    @State private var version: UUID?
    @State private var showAssistant = true
    @State private var showAdapt = false
    @State private var showGroups = false
    @State private var showReferences = false
    @State private var form: FormRequest?
    @State private var deletingSequence: SequenceCours?
    @State private var exportMessage: String?

    private struct FormRequest: Identifiable {
        let id = UUID()
        let sequence: SequenceCours?
    }

    private var selectedSeance: Seance? { seances.first { $0.id == selection } }

    private var columns: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
                .toolbar {
                    Button { form = FormRequest(sequence: nil) } label: {
                        Label("Nouvelle séquence", systemImage: "square.and.pencil")
                    }
                    .keyboardShortcut("n", modifiers: .command)
                    .help("Nouvelle séquence (⌘N)")
                }
        } detail: {
            detail
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        UpdateBar()
                        StructuringBar()
                        AdaptationBar()
                    }
                }
                .inspector(isPresented: $showAssistant) {
                    AssistantPanel()
                        .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
                }
                .toolbar { ToolbarItemGroup { toolbarButtons } }
        }
    }

    var body: some View {
        columns
        .sheet(item: $form) { request in
            SequenceForm(sequence: request.sequence) { notion, cycle, count in
                if let sequence = request.sequence {
                    sequence.notion = notion
                    sequence.cycle = cycle
                } else {
                    create(notion: notion, cycle: cycle, count: count)
                }
            }
        }
        .sheet(isPresented: $showGroups) { GroupSettingsSheet() }
        .sheet(isPresented: $showReferences) { ReferencesSheet() }
        .sheet(isPresented: Binding(get: { app.setup.isPresented }, set: { app.setup.isPresented = $0 })) { SetupView() }
        .focusedSceneValue(\.exportPDF, { exportPDF(wholeSequence: false) })
        .alert("Export en PDF", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(exportMessage ?? "")
        }
        .confirmationDialog(
            "Supprimer la séquence « \(deletingSequence?.notion ?? "") » ?",
            isPresented: Binding(get: { deletingSequence != nil }, set: { if !$0 { deletingSequence = nil } }),
            presenting: deletingSequence
        ) { sequence in
            Button("Supprimer la séquence et ses séances", role: .destructive) { delete(sequence) }
        } message: { sequence in
            Text("Ses \(sequence.seances.count) séance(s) et leurs versions adaptées seront supprimées aussi.")
        }
        .onAppear {
            GroupSettingsSheet.seedDefaults(in: context)
            ReferenceArtistique.seedDefaults(in: context)
            if selection == nil { selection = seances.first?.id }
            if let sequence = selectedSeance?.sequence { expanded.insert(sequence.id) }
        }
        .onChange(of: selectedSeance?.context, initial: true) { _, context in app.seanceContext = context }
    }

    // MARK: Barre latérale

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Séquences") {
                ForEach(sequences) { sequence in
                    DisclosureGroup(isExpanded: isExpanded(sequence)) {
                        ForEach(sequence.orderedSeances) { seance in
                            Text(seance.label)
                                .tag(seance.id)
                                .contextMenu { seanceMenu(seance) }
                        }
                        .onMove { move(in: sequence, from: $0, to: $1) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sequence.notion).fontWeight(.medium)
                            Text("Cycle \(sequence.cycle), \(sequence.seances.count) h").font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(sequence.id)
                        .contextMenu {
                            Button("Ajouter une séance") { addSeance(to: sequence) }
                            Button("Modifier la séquence…") { form = FormRequest(sequence: sequence) }
                            Divider()
                            Button("Supprimer…", role: .destructive) { deletingSequence = sequence }
                        }
                    }
                }
            }
            let loose = seances.filter { $0.sequence == nil }
            if !loose.isEmpty {
                Section("Séances sans séquence") {
                    ForEach(loose) { seance in
                        Text(seance.label)
                            .tag(seance.id)
                            .contextMenu { seanceMenu(seance) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func seanceMenu(_ seance: Seance) -> some View {
        let others = sequences.filter { $0.id != seance.sequence?.id }
        if !others.isEmpty {
            Menu("Déplacer dans la séquence") {
                ForEach(others) { sequence in
                    Button(sequence.notion) {
                        sequence.append(seance, in: context)
                        expanded.insert(sequence.id)
                    }
                }
            }
            Divider()
        }
        Button("Supprimer", role: .destructive) { delete(seance) }
    }

    private func isExpanded(_ sequence: SequenceCours) -> Binding<Bool> {
        let id = sequence.id
        return Binding(
            get: { expanded.contains(id) },
            set: { isOpen in
                if isOpen { expanded.insert(id) } else { expanded.remove(id) }
            }
        )
    }

    // MARK: Page

    @ViewBuilder
    private var detail: some View {
        if let seance = selectedSeance {
            SeanceEditor(seance: seance, groups: groups, version: $version)
                .id(seance.id)
        } else if let sequence = sequences.first(where: { $0.id == selection }) {
            SequenceOverview(
                sequence: sequence,
                onOpen: { seance in
                    expanded.insert(sequence.id)
                    selection = seance.id
                },
                onAdd: { addSeance(to: sequence) },
                onEdit: { form = FormRequest(sequence: sequence) }
            )
            .id(sequence.id)
        } else {
            ContentUnavailableView {
                Label("Aucune séance sélectionnée", systemImage: "paintpalette")
            } description: {
                Text("Créez une séquence avec ⌘N : un cycle, une notion et une page par séance de 1 heure.")
            } actions: {
                Button("Nouvelle séquence…") { form = FormRequest(sequence: nil) }
            }
        }
    }

    @ViewBuilder
    private var toolbarButtons: some View {
        DictationButton()
        Button { showAdapt = true } label: {
            Label("Adapter", systemImage: "person.2")
        }
        .help("Adapter la séance ou la séquence à vos groupes de niveau")
        .disabled(selectedSeance == nil)
        .popover(isPresented: $showAdapt, arrowEdge: .bottom) {
            if let seance = selectedSeance {
                AdaptPopover(
                    seance: seance,
                    groups: groups,
                    onStart: { group in
                        version = group
                        showAdapt = false
                    },
                    onEditGroups: {
                        showAdapt = false
                        // La fenêtre ne s'ouvre qu'une fois le menu refermé.
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(300))
                            showGroups = true
                        }
                    }
                )
            }
        }
        Menu {
            Button("Cette séance…") { exportPDF(wholeSequence: false) }
            if selectedSeance?.sequence != nil {
                Button("Toute la séquence…") { exportPDF(wholeSequence: true) }
            }
        } label: {
            Label("Exporter en PDF", systemImage: "square.and.arrow.up")
        }
        .help("Exporter en PDF la version affichée (⇧⌘E)")
        .disabled(selectedSeance == nil)
        Button { showAssistant.toggle() } label: {
            Label("Assistant", systemImage: "sparkles")
        }
        .help("Afficher ou masquer l'assistant")
        Button { showReferences = true } label: {
            Label("Références", systemImage: "books.vertical")
        }
        .help("Références artistiques par notion, consultées par l'IA")
        Button { app.bulletins.showRemarks() } label: {
            Label("Remarques de bulletin", systemImage: "text.bubble")
        }
        .help("Remarques de bulletin dont l'IA s'inspire")
        Button { showGroups = true } label: {
            Label("Groupes de niveau", systemImage: "slider.horizontal.3")
        }
        .help("Groupes de niveau et consignes pour l'IA")
    }

    // MARK: Actions

    private func create(notion: String, cycle: Int, count: Int) {
        let sequence = SequenceCours(notion: notion, cycle: cycle)
        context.insert(sequence)
        for _ in 0..<count { sequence.append(in: context) }
        try? context.save()
        expanded.insert(sequence.id)
        version = nil
        // La page de la séquence : c'est là qu'on écrit le thème et qu'on structure les séances.
        selection = sequence.id
    }

    /// Exporte la version affichée (original ou groupe) de la séance ou de toute la séquence.
    private func exportPDF(wholeSequence: Bool) {
        guard let seance = selectedSeance else { return }
        let group = groups.first { $0.id == version }
        let sequence = wholeSequence ? seance.sequence : nil
        let sources = sequence?.orderedSeances ?? [seance]
        let documents = sources.compactMap { source -> String? in
            let text = group.map { source.variante(for: $0)?.content ?? "" } ?? source.content
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // Le titre de la séance, sauf si le texte commence déjà par un titre.
            let title = sequence == nil ? source.title.trimmingCharacters(in: .whitespacesAndNewlines) : source.label
            return title.isEmpty || text.hasPrefix("# ") ? text : "# \(title)\n\n\(text)"
        }
        guard !documents.isEmpty else {
            exportMessage = "Cette version est vide : il n'y a rien à exporter."
            return
        }
        // Le nom du groupe va dans le nom du fichier, pas sur la feuille des élèves.
        let name = [sequence?.notion ?? seance.label, group?.name].compactMap { $0 }.joined(separator: " – ")
        do {
            let saved = try PDFExporter.save(documents, suggestedName: name)
            let missing = sources.count - documents.count
            if saved, missing > 0 {
                exportMessage = "PDF enregistré. \(missing) séance(s) sans texte dans cette version n'y figurent pas."
            }
        } catch {
            exportMessage = error.localizedDescription
        }
    }

    private func addSeance(to sequence: SequenceCours) {
        let seance = sequence.append(in: context)
        try? context.save()
        expanded.insert(sequence.id)
        selection = seance.id
    }

    private func move(in sequence: SequenceCours, from source: IndexSet, to destination: Int) {
        var ordered = sequence.orderedSeances
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, seance) in ordered.enumerated() { seance.position = index }
    }

    private func delete(_ seance: Seance) {
        if selection == seance.id { selection = seance.sequence?.id }
        context.delete(seance)
        try? context.save()
    }

    private func delete(_ sequence: SequenceCours) {
        if selection == sequence.id || selectedSeance?.sequence?.id == sequence.id { selection = nil }
        context.delete(sequence)
        try? context.save()
    }
}

/// Titre, onglets des versions et texte, avec le bandeau d'autorisation si nécessaire.
struct SeanceEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Bindable var seance: Seance
    let groups: [GroupeNiveau]
    @Binding var version: UUID?
    @State private var confirmsOverwrite = false

    /// Groupe de l'onglet affiché (`nil` = original, y compris si le groupe n'existe plus).
    private var group: GroupeNiveau? { groups.first { $0.id == version } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if app.settings.dictationHotkeyEnabled && !app.accessibilityTrusted {
                AccessibilityBanner()
            }
            if let place = seance.context {
                Text("\(place.notion), cycle \(place.cycle). Séance \(place.number) sur \(place.count), 1 h")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
            }
            TextField("Titre de la séance", text: $seance.title)
                .textFieldStyle(.plain)
                .font(.title2.bold())
                .padding(.horizontal, 24)
                .padding(.top, seance.sequence == nil ? 16 : 4)
                .padding(.bottom, 4)
            if !groups.isEmpty {
                VersionTabs(seance: seance, groups: groups, selection: Binding(get: { group?.id }, set: { version = $0 }))
            }
            if let group {
                if let variant = seance.variante(for: group) {
                    changeBanner(variant, group: group)
                    editor(variantBinding(variant)).id(variant.id)
                } else {
                    missingVersion(group)
                }
            } else {
                editor(contentBinding).id(seance.id)
            }
        }
        .confirmationDialog("Remplacer cette version ?", isPresented: $confirmsOverwrite) {
            Button("Remplacer", role: .destructive) { adaptCurrent() }
        } message: {
            Text("Vous l'avez retouchée à la main : vos changements seront perdus.")
        }
    }

    private func editor(_ text: Binding<String>) -> some View {
        MarkdownEditor(text: text, proxy: app.editor)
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

    // MARK: Versions adaptées

    /// L'original a changé depuis l'adaptation : on propose de la refaire.
    @ViewBuilder
    private func changeBanner(_ variant: Variante, group: GroupeNiveau) -> some View {
        let status = VariantSync.status(of: variant.snapshot, master: seance.content)
        let decision = VariantSync.decisionAfterMasterEdit(status)
        if decision != .none, !app.adaptation.isAdapting(seance: seance.id, group: group.id) {
            HStack {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("L'original a changé depuis cette adaptation.")
                Spacer()
                Button("Adapter à nouveau") {
                    if decision == .askBeforeOverwriting { confirmsOverwrite = true } else { adaptCurrent() }
                }
                .disabled(app.isBusy || !group.hasRules || !seance.hasText)
            }
            .font(.callout)
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
            .background(.yellow.opacity(0.12))
        }
    }

    @ViewBuilder
    private func missingVersion(_ group: GroupeNiveau) -> some View {
        let adaptation = app.adaptation
        if adaptation.isAdapting(seance: seance.id, group: group.id) {
            let isCurrent = adaptation.current?.seanceID == seance.id && adaptation.current?.group.id == group.id
            MarkdownPreview(text: isCurrent && !adaptation.partialText.isEmpty ? AIMarkdown.normalize(adaptation.partialText) : "L'adaptation apparaîtra ici.")
                .padding(.horizontal, 20)
                .frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Pas encore de version « \(group.name) »", systemImage: "person.2")
            } description: {
                Text(missingReason(group))
            } actions: {
                Button("Adapter cette séance") { adaptCurrent() }
                    .disabled(app.isBusy || !group.hasRules || !seance.hasText)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func missingReason(_ group: GroupeNiveau) -> String {
        if !seance.hasText { return "Écrivez d'abord la séance dans l'onglet « Original »." }
        if !group.hasRules { return "Écrivez d'abord la consigne de ce groupe (bouton de réglage en haut à droite)." }
        return "L'IA réécrit la séance en suivant la consigne de ce groupe. L'original n'est pas modifié."
    }

    private func adaptCurrent() {
        guard let group else { return }
        app.adapt([(seance, group)], in: context)
    }

    // MARK: Textes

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

    private func variantBinding(_ variant: Variante) -> Binding<String> {
        Binding(
            get: { variant.content },
            set: { newValue in
                guard newValue != variant.content else { return }
                variant.content = newValue
                variant.updatedAt = Date()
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
