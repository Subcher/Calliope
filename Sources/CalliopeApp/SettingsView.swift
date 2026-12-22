#if os(macOS)
import AppKit
import SwiftUI
import CalliopeCore
import STTService

/// Fenêtre Réglages (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            EditorSettings()
                .tabItem { Label("Éditeur", systemImage: "textformat") }
            ModelSettings()
                .tabItem { Label("Modèle", systemImage: "cpu") }
            DictationSettings()
                .tabItem { Label("Dictée", systemImage: "mic") }
            TemplateSettings()
                .tabItem { Label("Prompts", systemImage: "doc.text") }
        }
        .frame(width: 560, height: 460)
    }
}

private struct EditorSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let choice = app.settings.editorFont
        Form {
            Section {
                Picker("Police", selection: $app.settings.editorFont) {
                    ForEach(EditorFont.suggestions) { Text($0.title).tag($0.id) }
                    Divider()
                    ForEach(EditorFont.others) { Text($0.title).tag($0.id) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Le portrait au fusain").font(EditorFont.swiftUIFont(size: 19, bold: true, choice: choice))
                    Text("Les élèves observent « La Joconde », puis réalisent un croquis à l'œil nu.")
                        .font(EditorFont.swiftUIFont(size: 14, choice: choice))
                }
                .padding(.vertical, 4)
            } footer: {
                Text("La police change l'affichage de toutes les séances ; le Markdown enregistré et exporté n'en contient pas. OpenDyslexic a été dessinée pour les personnes dyslexiques ; les citations n'y sont pas en italique, plus difficile à lire.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModelSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Form {
            Section {
                Picker("Modèle", selection: modelSelection) {
                    Text("Automatique (\(ModelRecommendation.forTier(app.system.memoryTier).llmModel), selon la RAM)")
                        .tag(String?.none)
                    ForEach(app.installedModels) { model in
                        Text(model.name).tag(String?.some(model.name))
                    }
                }
                if let problem = app.ollamaProblem {
                    Text(problem).font(.callout).foregroundStyle(.orange)
                }
                Button("Actualiser la liste") { Task { await app.refreshModels() } }
            } footer: {
                Text("RAM détectée : \(app.system.memoryGB) Go. Installez d'autres modèles avec « ollama pull » dans le Terminal (vérifiez leur taille avant).")
            }

            Section {
                Picker("Réflexion avant de répondre", selection: $app.settings.llmThinking) {
                    Text("Selon le modèle (recommandé)").tag(Bool?.none)
                    Text("Désactivée (plus rapide)").tag(Bool?.some(false))
                }
                Stepper("Longueur maximale : \(app.settings.llmMaxOutputTokens) tokens",
                        value: $app.settings.llmMaxOutputTokens, in: 1024...16384, step: 1024)
                Stepper("Contexte : \(app.settings.llmContextLength) tokens",
                        value: $app.settings.llmContextLength, in: 4096...32768, step: 2048)
            } footer: {
                Text("La réflexion améliore les réponses mais retarde le premier mot d'une à deux minutes.")
            }

            Section("Serveur") {
                TextField("Adresse d'Ollama", text: urlText)
            }
        }
        .formStyle(.grouped)
    }

    private var modelSelection: Binding<String?> {
        Binding(get: { app.settings.llmModel }, set: { app.settings.llmModel = $0 })
    }

    private var urlText: Binding<String> {
        Binding(
            get: { app.settings.ollamaBaseURL.absoluteString },
            set: { text in
                if let url = URL(string: text), url.scheme != nil { app.settings.ollamaBaseURL = url }
            }
        )
    }
}

private struct DictationSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let omitted = WhisperPrompt.omittedTerms(from: app.settings.whisperVocabulary)
        Form {
            Section {
                Toggle("Dicter partout avec la touche fn / 🌐 (un appui pour lancer, un autre pour arrêter)", isOn: $app.settings.dictationHotkeyEnabled)
                if app.settings.dictationHotkeyEnabled && !app.accessibilityTrusted {
                    HStack {
                        Text("Autorisation « Accessibilité » nécessaire.").foregroundStyle(.orange)
                        Button("Autoriser…") { app.requestAccessibility() }
                    }
                }
            } footer: {
                Text("Dans Réglages Système › Clavier, réglez « Appuyer sur la touche 🌐 pour » sur « Ne rien faire », et changez le raccourci de la dictée d'Apple s'il utilise 🌐.")
            }

            Section {
                TextEditor(text: $app.settings.whisperVocabulary)
                    .font(.body)
                    .frame(minHeight: 110)
                if !omitted.isEmpty {
                    Text("Trop long : ces termes seront ignorés : \(omitted.joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Button("Rétablir le vocabulaire par défaut") {
                    app.settings.whisperVocabulary = AppSettings.defaultWhisperVocabulary
                }
            } header: {
                Text("Vocabulaire (aide Whisper à bien écrire les mots rares)")
            } footer: {
                Text("Termes séparés par des virgules. Inutile d'y mettre les mots courants.")
            }

            Section {
                LabeledContent("Modèle", value: app.settings.effectiveWhisperModel(for: app.system))
                LabeledContent("État", value: dictationState)
            }
        }
        .formStyle(.grouped)
    }

    private var dictationState: String {
        if let problem = app.dictation.modelProblem { return problem }
        return app.dictation.modelReady ? "Prêt" : "Chargement…"
    }
}

private struct TemplateSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                LabeledContent("Dossier", value: app.templatesDirectory.path)
                HStack {
                    Button("Ouvrir dans le Finder") {
                        NSWorkspace.shared.open(app.templatesDirectory)
                    }
                    Button("Recharger les prompts") { app.reloadTemplates() }
                }
            } footer: {
                Text("Chaque action de l'assistant correspond à un fichier Markdown modifiable. Le fichier « systeme.md » décrit la structure d'une séance. Après modification, cliquez sur « Recharger ».")
            }
            if !app.templates.problems.isEmpty {
                Section("Problèmes") {
                    ForEach(app.templates.problems.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                        Text("\(entry.key) : \(entry.value)").foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
