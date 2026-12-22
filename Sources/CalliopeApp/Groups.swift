#if os(macOS)
import SwiftUI
import SwiftData
import LevelService
import Persistence

/// Réglages des groupes de niveau : un nom et la consigne donnée à l'IA pour chacun.
struct GroupSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\GroupeNiveau.sortIndex), SortDescriptor(\GroupeNiveau.createdAt)]) private var groups: [GroupeNiveau]
    @State private var selection: UUID?
    @State private var deleting: GroupeNiveau?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Groupes de niveau").font(.headline)
            Text("Pour chaque groupe, décrivez les élèves et les règles que l'IA doit suivre pour adapter vos séances.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    List(selection: $selection) {
                        ForEach(groups) { group in
                            Text(group.name.isEmpty ? "Sans nom" : group.name).tag(group.id)
                        }
                    }
                    .listStyle(.bordered)
                    HStack {
                        Button(action: add) { Label("Ajouter", systemImage: "plus") }
                            .help("Ajouter un groupe")
                        Button { deleting = selected } label: { Label("Supprimer", systemImage: "minus") }
                            .help("Supprimer le groupe choisi")
                            .disabled(selected == nil)
                    }
                    .controlSize(.small)
                }
                .frame(width: 230)

                if let group = selected {
                    GroupEditor(group: group).id(group.id)
                } else {
                    Text(groups.isEmpty ? "Ajoutez un premier groupe." : "Choisissez un groupe.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack {
                Text("Ces consignes restent sur ce Mac.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Terminé") {
                    try? context.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 860, minHeight: 620)
        .onAppear { if selection == nil { selection = groups.first?.id } }
        .confirmationDialog(
            "Supprimer le groupe « \(deleting?.name ?? "") » ?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { group in
            Button("Supprimer", role: .destructive) { delete(group) }
        } message: { _ in
            Text("Toutes les versions adaptées pour ce groupe seront supprimées aussi.")
        }
    }

    private var selected: GroupeNiveau? { groups.first { $0.id == selection } }

    private func add() {
        let group = GroupeNiveau(name: "Nouveau groupe", sortIndex: (groups.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(group)
        selection = group.id
    }

    private func delete(_ group: GroupeNiveau) {
        selection = groups.first { $0.id != group.id }?.id
        context.delete(group)
        try? context.save()
    }

    /// Premier lancement : deux groupes d'exemple. S'ils sont supprimés, ils ne reviennent pas.
    static func seedDefaults(in context: ModelContext) {
        let key = "groupesDeNiveauInitialises"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard (try? context.fetchCount(FetchDescriptor<GroupeNiveau>())) == 0 else { return }
        for (index, group) in LevelGroupDescription.defaults.enumerated() {
            context.insert(GroupeNiveau(name: group.name, levelDescription: group.description, sortIndex: index))
        }
        try? context.save()
    }
}

private struct GroupEditor: View {
    @Bindable var group: GroupeNiveau

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Nom du groupe", text: $group.name).textFieldStyle(.roundedBorder)
            Text("Consigne pour l'IA").font(.subheadline)
            TextEditor(text: $group.levelDescription)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
            Text("Par exemple : longueur des consignes, vocabulaire, aides, nombre d'étapes, temps de pratique. Évitez les noms d'élèves.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
#endif
