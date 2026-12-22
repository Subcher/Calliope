#if os(macOS)
import SwiftUI
import SwiftData
import LLMService
import Persistence

/// Carnet de références artistiques, classées par notion. L'IA y pioche quand elle en a besoin.
struct ReferencesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \ReferenceArtistique.createdAt) private var references: [ReferenceArtistique]
    @State private var notion: ArtNotion? = .forme

    var body: some View {
        let shown = references.filter { $0.notion == notion }
        VStack(alignment: .leading, spacing: 12) {
            Text("Références artistiques").font(.headline)
            Text("Ajoutez vos œuvres et artistes pour chaque notion. L'assistant les consulte pour structurer, développer ou proposer des exercices.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                List(selection: $notion) {
                    ForEach(ArtNotion.allCases) { item in
                        Text(item == .geste ? "Geste (corps)" : item.title)
                            .badge(references.filter { $0.notion == item }.count)
                            .tag(item)
                    }
                }
                .listStyle(.bordered)
                .frame(width: 200)

                VStack(alignment: .leading, spacing: 8) {
                    if shown.isEmpty {
                        Text("Aucune référence pour cette notion.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(shown) { reference in
                                    ReferenceCard(reference: reference) { context.delete(reference) }
                                }
                            }
                            .padding(2)
                        }
                    }
                    Button(action: add) { Label("Ajouter une référence", systemImage: "plus") }
                        .disabled(notion == nil)
                        .help("Ajouter une œuvre ou un artiste à cette notion")
                }
            }
            HStack {
                Text("Le carnet reste sur ce Mac.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Terminé") {
                    // Les fiches laissées vides ne servent à rien.
                    for reference in references where reference.isEmpty { context.delete(reference) }
                    try? context.save()
                    dismiss()
                }
                // Pas Retour : il sert dans les champs.
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 860, minHeight: 620)
    }

    private func add() {
        guard let notion else { return }
        context.insert(ReferenceArtistique(notion: notion))
    }
}

private struct ReferenceCard: View {
    @Bindable var reference: ReferenceArtistique
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Artiste", text: $reference.artist)
                TextField("Œuvre", text: $reference.title)
                TextField("Date", text: $reference.date).frame(width: 90)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Supprimer cette référence")
            }
            TextField("Ce qu'elle montre, comment l'utiliser en classe…", text: $reference.notes, axis: .vertical)
                .lineLimit(2...6)
        }
        .textFieldStyle(.roundedBorder)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
#endif
