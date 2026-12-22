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

    private static let suggestions = ["Forme", "Espace", "Lumière", "Couleur", "Matière", "Geste", "Corps", "Support", "Outil", "Temps"]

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
                HStack {
                    TextField("Notion", text: $notion, prompt: Text("La lumière, l'espace…"))
                    Menu("Idées") {
                        ForEach(Self.suggestions, id: \.self) { idea in
                            Button(idea) { notion = idea }
                        }
                    }
                    .fixedSize()
                    .help("Quelques notions d'arts plastiques")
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
                    onSave(trimmedNotion, cycle, count)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedNotion.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var trimmedNotion: String { notion.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Page affichée quand on clique sur la séquence elle-même : ses séances.
struct SequenceOverview: View {
    let sequence: SequenceCours
    let onOpen: (Seance) -> Void
    let onAdd: () -> Void
    let onEdit: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(sequence.notion).font(.title.bold())
                Text("Cycle \(sequence.cycle) (\(SeanceContext.classes(ofCycle: sequence.cycle))), \(sequence.seances.count) h de cours")
                    .foregroundStyle(.secondary)
                ForEach(sequence.orderedSeances) { seance in
                    Button { onOpen(seance) } label: {
                        HStack {
                            Text(seance.label)
                            Spacer()
                            if !seance.hasText { Text("vide").foregroundStyle(.secondary) }
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                HStack {
                    Button("Ajouter une séance", action: onAdd)
                    Button("Modifier la séquence…", action: onEdit)
                }
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
