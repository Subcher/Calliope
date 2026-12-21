// Calliope : application macOS (jalon J1).
//
// Fenêtre principale : liste des séances à gauche, éditeur Markdown au centre, assistant à droite.
// Dictée : bouton micro (ou ⇧⌘D) dans Calliope, ou touche fn partout dans macOS
// (un appui pour lancer, un autre pour arrêter ; Échap annule).

#if os(macOS)
import SwiftUI
import SwiftData
import Persistence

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
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup("Calliope") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
                .task { model.start() }
        }
        .modelContainer(container)
        .commands {
            CommandMenu("Dictée") {
                Button("Dicter / arrêter") { model.dictation.toggle() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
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
