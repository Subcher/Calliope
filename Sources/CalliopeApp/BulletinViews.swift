#if os(macOS)
import SwiftUI
import SwiftData
import LLMService
import Persistence

/// Bouton affiché au-dessus de la sélection, dans Safari.
struct SelectionButtonView: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Reformuler", systemImage: "sparkles")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// Fenêtre de reformulation d'une remarque.
struct RewriteView: View {
    @Bindable var rewriter: RemarkRewriter
    let onGenerate: () -> Void
    let onReplace: () -> Void
    let onShowRemarks: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Votre remarque").font(.headline)
            ScrollView {
                Text(rewriter.original.isEmpty ? "Aucun texte" : rewriter.original)
                    .foregroundStyle(rewriter.original.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(minHeight: 50, maxHeight: 90)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

            Text("Comment la reformuler ? (facultatif)").font(.headline)
            HStack {
                TextField("Par exemple : plus encourageant, plus court…", text: $rewriter.instruction)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onGenerate)
                if rewriter.isRunning {
                    Button("Arrêter") { rewriter.stop() }
                } else {
                    Button(rewriter.proposal.isEmpty ? "Reformuler" : "Autre version", action: onGenerate)
                        .disabled(!rewriter.canGenerate)
                }
            }

            HStack {
                Text("Proposition").font(.headline)
                if rewriter.isRunning {
                    ProgressView().controlSize(.small)
                    Text(rewriter.phase == .waiting ? "Préparation…" : "Rédaction…").foregroundStyle(.secondary)
                }
                Spacer()
                if !rewriter.proposal.isEmpty {
                    Text("\(rewriter.proposal.count) caractères").font(.caption).foregroundStyle(.secondary)
                }
            }
            TextEditor(text: $rewriter.proposal)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
                .disabled(rewriter.phase != .done)
                .frame(minHeight: 100)

            if let notice = rewriter.notice {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Mes remarques…", action: onShowRemarks)
                    .help("Les remarques dont l'IA s'inspire")
                Spacer()
                Button("Copier") { PasteInserter.copy(rewriter.proposal) }
                    .disabled(!rewriter.canReplace)
                Button("Remplacer", action: onReplace)
                    .buttonStyle(.borderedProminent)
                    .disabled(!rewriter.canReplace)
                    .help("Écrire la proposition à la place de votre remarque")
            }
        }
        .padding(16)
        .frame(minWidth: 440, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity)
    }
}

/// Remarques de l'enseignant, par catégorie. L'IA s'en inspire pour reformuler.
struct RemarksView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\CategorieRemarques.sortIndex), SortDescriptor(\CategorieRemarques.createdAt)])
    private var categories: [CategorieRemarques]
    @State private var selection: UUID?
    @State private var deleting: CategorieRemarques?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Écrivez ou collez vos remarques habituelles, une par ligne. L'IA s'inspire de leur ton et de leur vocabulaire, surtout de celles qui ressemblent à la remarque à reformuler. Pour l'appréciation de la classe, elle lit les catégories dont le nom contient « classe ».")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    List(selection: $selection) {
                        ForEach(categories) { category in
                            Text(category.name.isEmpty ? "Sans nom" : category.name)
                                .badge(category.remarks.count)
                                .tag(category.id)
                        }
                    }
                    .listStyle(.bordered)
                    HStack {
                        Button(action: add) { Label("Ajouter", systemImage: "plus") }
                            .help("Ajouter une catégorie")
                        Button { deleting = selected } label: { Label("Supprimer", systemImage: "minus") }
                            .help("Supprimer la catégorie choisie")
                            .disabled(selected == nil)
                    }
                    .controlSize(.small)
                }
                .frame(width: 240)

                if let category = selected {
                    RemarkCategoryEditor(category: category).id(category.id)
                } else {
                    Text(categories.isEmpty ? "Ajoutez une première catégorie." : "Choisissez une catégorie.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Text("Ces remarques restent sur ce Mac. Évitez les noms d'élèves.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 660, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .onAppear {
            CategorieRemarques.seedDefaults(in: context)
            if selection == nil { selection = categories.first?.id }
        }
        .onChange(of: categories.count) { if selected == nil { selection = categories.first?.id } }
        .confirmationDialog(
            "Supprimer la catégorie « \(deleting?.name ?? "") » ?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { category in
            Button("Supprimer", role: .destructive) { delete(category) }
        } message: { category in
            Text("Ses \(category.remarks.count) remarque(s) seront supprimées aussi.")
        }
    }

    private var selected: CategorieRemarques? { categories.first { $0.id == selection } }

    private func add() {
        let category = CategorieRemarques(name: "Nouvelle catégorie", sortIndex: (categories.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(category)
        selection = category.id
    }

    private func delete(_ category: CategorieRemarques) {
        selection = categories.first { $0.id != category.id }?.id
        context.delete(category)
        try? context.save()
    }
}

private struct RemarkCategoryEditor: View {
    @Bindable var category: CategorieRemarques

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Nom de la catégorie", text: $category.name).textFieldStyle(.roundedBorder)
            Text("Une remarque par ligne").font(.subheadline)
            TextEditor(text: $category.text)
                .font(.body)
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
        }
    }
}
#endif
