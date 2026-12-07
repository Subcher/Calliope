// Squelette de l'application (jalon J1 à compléter sur Mac).
//
// Pour l'instant : fenêtre avec la liste des séances et un éditeur de texte simple,
// afin de valider la chaîne de compilation, la persistance SwiftData et le script
// `Scripts/make-app.sh`. Dictée, panneau IA et groupes arrivent aux jalons suivants.

#if os(macOS)
import SwiftUI
import SwiftData
import CalliopeCore
import LLMService
import Persistence

@main
struct CalliopeApp: App {
    let container: ModelContainer

    init() {
        // Recopie les templates par défaut manquants (sans écraser ceux modifiés par l'utilisateur).
        let paths = AppPaths.standard
        let settings = paths.loadSettings()
        let templates = TemplateStore(directory: settings.templatesDirectory ?? paths.defaultTemplatesDirectory)
        if let seed = TemplateStore.defaultSeedDirectory() {
            _ = try? templates.seedMissingTemplates(from: seed)
        }

        do {
            container = try CalliopeStore.makeContainer()
        } catch {
            fatalError("Impossible d'ouvrir la base de données : \(error)")
        }
    }

    var body: some Scene {
        WindowGroup("Calliope") {
            ContentView()
                .frame(minWidth: 900, minHeight: 600)
        }
        .modelContainer(container)
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Seance.updatedAt, order: .reverse) private var seances: [Seance]
    @State private var selection: Seance.ID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Séances") {
                    ForEach(seances) { seance in
                        Text(seance.title.isEmpty ? "Sans titre" : seance.title)
                            .tag(seance.id)
                    }
                    .onDelete(perform: delete)
                }
            }
            .toolbar {
                Button(action: add) {
                    Label("Nouvelle séance", systemImage: "plus")
                }
            }
        } detail: {
            if let seance = seances.first(where: { $0.id == selection }) {
                SeanceEditor(seance: seance)
            } else {
                ContentUnavailableView("Aucune séance sélectionnée", systemImage: "paintpalette")
            }
        }
    }

    private func add() {
        let seance = Seance()
        context.insert(seance)
        selection = seance.id
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets { context.delete(seances[index]) }
    }
}

struct SeanceEditor: View {
    @Bindable var seance: Seance

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Titre", text: $seance.title)
                .textFieldStyle(.plain)
                .font(.title2.bold())
            TextEditor(text: $seance.content)
                .font(.body.monospaced())
        }
        .padding()
        .onChange(of: seance.content) { seance.updatedAt = Date() }
    }
}

#else

/// Sous Linux, seule la logique est compilée et testée ; l'application est macOS uniquement.
@main
enum CalliopeApp {
    static func main() {
        print("Calliope est une application macOS. Sous Linux, utilisez `swift test`.")
    }
}

#endif
