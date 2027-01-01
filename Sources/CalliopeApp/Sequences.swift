#if os(macOS)
import SwiftUI
import SwiftData
import LLMService
import Persistence

/// Fenêtre « Nouvelle séquence » (ou modification) : cycle, notion, nombre de séances.
struct SequenceForm: View {
    @Environment(\.dismiss) private var dismiss
    /// `nil` = création.
    let sequence: SequenceCours?
    let onSave: (_ notion: String, _ cycle: Int, _ count: Int) -> Void

    @State private var notion: String
    @State private var cycle: Int
    @State private var count = 4

    init(sequence: SequenceCours?, onSave: @escaping (_ notion: String, _ cycle: Int, _ count: Int) -> Void) {
        self.sequence = sequence
        self.onSave = onSave
        _notion = State(initialValue: sequence?.notion ?? "")
        _cycle = State(initialValue: sequence?.cycle ?? 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(sequence == nil ? "Nouvelle séquence" : "Modifier la séquence").font(.headline)
            Form {
                Picker("Cycle", selection: $cycle) {
                    ForEach([3, 4], id: \.self) { cycle in
                        Text("Cycle \(cycle) (\(SeanceContext.classes(ofCycle: cycle)))").tag(cycle)
                    }
                }
                .pickerStyle(.radioGroup)
                .onChange(of: cycle) { old, new in
                    // « Geste » au cycle 4, « Corps » au cycle 3.
                    if notion == ArtNotion.geste.title(forCycle: old) { notion = ArtNotion.geste.title(forCycle: new) }
                }
                Picker("Notion", selection: $notion) {
                    if notion.isEmpty { Text("Choisir…").tag("") }
                    // Une séquence d'avant garde sa notion écrite à la main.
                    if let custom { Text(custom).tag(custom) }
                    ForEach(titles, id: \.self) { Text($0).tag($0) }
                }
                if sequence == nil {
                    Stepper(value: $count, in: 1...15) {
                        Text("Nombre de séances : \(count) (\(count) h de cours)")
                    }
                }
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(sequence == nil ? "Créer" : "Enregistrer") {
                    onSave(notion, cycle, count)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(notion.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Les neuf notions du programme.
    private var titles: [String] { ArtNotion.allCases.map { $0.title(forCycle: cycle) } }

    private var custom: String? {
        guard let current = sequence?.notion, !current.isEmpty,
              !ArtNotion.allCases.contains(where: { [$0.title(forCycle: 3), $0.title(forCycle: 4)].contains(current) })
        else { return nil }
        return current
    }
}

/// Page de la séquence : thème, informations, et « Structurer les séances ».
struct SequenceOverview: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Bindable var sequence: SequenceCours
    let onOpen: (Seance) -> Void
    let onAdd: () -> Void
    let onEdit: () -> Void

    @State private var confirmsStructuring = false
    @State private var message: String? = nil
    @State private var programSeance: Seance?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sequence.notion).font(.title.bold())
                    Text("Cycle \(sequence.cycle) (\(SeanceContext.classes(ofCycle: sequence.cycle))), \(sequence.seances.count) h de cours")
                        .foregroundStyle(.secondary)
                }

                Text("Thème").font(.headline)
                TextField("Par exemple : l'ombre comme personnage", text: $sequence.theme)
                    .textFieldStyle(.roundedBorder)
                Text("Informations pour l'IA").font(.headline)
                TextEditor(text: $sequence.details)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
                    .frame(height: 150)
                Text("Objectifs, production finale, œuvres, matériel disponible, contraintes de la classe…")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                SequenceProgramSection(sequence: sequence)

                structureButton

                Divider()
                Text("Séances").font(.headline)
                ForEach(sequence.orderedSeances) { row($0) }
                HStack {
                    Button("Ajouter une séance", action: onAdd)
                    Button("Modifier la séquence…", action: onEdit)
                }
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $programSeance) { seance in
            if let program = app.programs[sequence.cycle] { SeanceProgramSheet(seance: seance, program: program) }
        }
    }

    private var structureButton: some View {
        let empty = sequence.orderedSeances.filter { !$0.hasText }
        let written = sequence.seances.count - empty.count
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if written > 0 { confirmsStructuring = true } else { structure(empty) }
            } label: {
                Label("Structurer les séances", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(app.isBusy || sequence.seances.isEmpty || !hasMaterial)
            .confirmationDialog("\(written) séance(s) contiennent déjà du texte", isPresented: $confirmsStructuring) {
                if !empty.isEmpty {
                    Button("Écrire seulement les séances vides (\(empty.count))") { structure(empty) }
                }
                Button("Réécrire toutes les séances") { structure(sequence.orderedSeances) }
            } message: {
                Text("L'IA part du texte existant pour les réécrire. Vous pourrez revenir au texte d'avant depuis cette page.")
            }
            Text(hasMaterial
                ? "L'IA prépare d'abord le plan de la séquence, puis écrit chaque séance de 1 heure. Comptez une à quelques minutes par séance."
                : "Écrivez d'abord un thème ou des informations.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hasMaterial: Bool {
        !(sequence.theme + sequence.details).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || sequence.seances.contains(where: \.hasText)
    }

    private func structure(_ seances: [Seance]) {
        try? context.save()
        message = app.structure(sequence, seances: seances, in: context)
    }

    private func programButton(_ seance: Seance, _ program: SchoolProgram) -> some View {
        let count = program.choice(for: seance).skills.count
        return Button { programSeance = seance } label: {
            Label(count == 0 ? "Compétences" : "\(count) compétence(s)", systemImage: count == 0 ? "circle.dashed" : "checkmark.seal")
        }
        .disabled(app.structuring.isRunning)
        .help(count == 0 ? "Aucune compétence associée : l'IA les choisira, ou choisissez-les ici" : "Voir ou changer les compétences de cette séance")
    }

    private func row(_ seance: Seance) -> some View {
        HStack {
            Button { onOpen(seance) } label: {
                HStack {
                    Text(seance.label)
                    Spacer()
                    if app.structuring.isWriting(seance.id) {
                        ProgressView().controlSize(.small)
                    } else if !seance.hasText {
                        Text("vide").foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let program = app.programs[sequence.cycle] { programButton(seance, program) }
            if seance.previousContent != nil {
                Button { seance.restorePreviousContent() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(app.structuring.isRunning)
                    .help("Revenir au texte d'avant la structuration (recliquez pour annuler)")
            }
        }
    }
}
#endif
