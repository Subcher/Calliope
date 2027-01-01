// Calliope : application macOS (jalon J1).
//
// Fenêtre principale : liste des séances à gauche, éditeur Markdown au centre, assistant à droite.
// Dictée : bouton micro (ou ⇧⌘D) dans Calliope, ou touche fn partout dans macOS
// (un appui pour lancer, un autre pour arrêter ; Échap annule).

#if os(macOS)
import SwiftUI
import SwiftData
import Persistence
import AppLogic

@main
struct CalliopeApp: App {
    @State private var model: AppModel
    private let container: ModelContainer

    init() {
        do {
            container = try CalliopeStore.makeContainer()
        } catch {
            fatalError("Impossible d'ouvrir la base de données : \(error)")
        }
        // Info-bulles plus rapides (en millisecondes ; environ 1,5 s par défaut).
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 400])
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup("Calliope") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
                .task { model.start(container: container) }
        }
        .modelContainer(container)
        .commands {
            CommandMenu("Format") {
                formatButton("Gras", key: "b") { $0.toggle(.bold) }
                formatButton("Italique", key: "i") { $0.toggle(.italic) }
                formatButton("Barré", key: "s", modifiers: [.command, .shift]) { $0.toggle(.strikethrough) }
                formatButton("Code", key: "e") { $0.toggle(.code) }
                Divider()
                formatButton("Texte", key: "0", modifiers: [.command, .option]) { $0.setBlock(.text) }
                formatButton("Titre 1", key: "1", modifiers: [.command, .option]) { $0.setBlock(.heading1) }
                formatButton("Titre 2", key: "2", modifiers: [.command, .option]) { $0.setBlock(.heading2) }
                formatButton("Titre 3", key: "3", modifiers: [.command, .option]) { $0.setBlock(.heading3) }
                formatButton("Liste à puces", key: "5", modifiers: [.command, .option]) { $0.setBlock(.bullet) }
                formatButton("Liste numérotée", key: "6", modifiers: [.command, .option]) { $0.setBlock(.numbered) }
                Divider()
                Menu("Police de la sélection") {
                    ForEach(EditorFont.suggestions) { choice in
                        Button(choice.title) {
                            if model.editor.isFocused { model.editor.setFont(choice.id) }
                        }
                    }
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Rechercher les mises à jour…") { model.updates.check(quietly: false) }
                Button("Vérifier l'installation…") {
                    model.setup.isPresented = true
                    Task { await model.setup.refresh() }
                }
            }
            ExportCommands()
            ProgramCommands()
            CommandMenu("Dictée") {
                Button("Dicter / arrêter") { model.dictation.toggle() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        Window("Programme officiel", id: ProgramWindow.id) {
            ProgramWindow()
                .environment(model)
        }
        .defaultSize(width: 800, height: 700)

        Settings {
            SettingsView()
                .environment(model)
        }
    }

    /// Commande du menu Format (mêmes raccourcis que Notion) : seulement si l'éditeur a le curseur,
    /// pour ne pas modifier le texte quand on tape le titre de la séance.
    private func formatButton(
        _ title: String,
        key: KeyEquivalent,
        modifiers: EventModifiers = .command,
        action: @escaping (EditorProxy) -> Void
    ) -> some View {
        Button(title) {
            if model.editor.isFocused { action(model.editor) }
        }
        .keyboardShortcut(key, modifiers: modifiers)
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
