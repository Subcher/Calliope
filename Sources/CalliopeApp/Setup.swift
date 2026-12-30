#if os(macOS)
import AppKit
import Observation
import SwiftUI
import AudioService
import CalliopeCore
import LLMService
import STTService

/// Ce qu'il faut à Calliope en plus de l'app : Ollama, un modèle d'IA et le modèle de dictée.
/// Rien n'est téléchargé sans l'accord de l'utilisateur, avec la taille affichée avant.
@MainActor
@Observable
final class SetupModel {
    enum Server { case unknown, missing, stopped, running }

    enum Work: Equatable {
        case idle
        case downloadingOllama(Double)
        case installingOllama
        case startingOllama
        case pulling(OllamaPullProgress)
        case loadingDictation
    }

    var isPresented = false
    private(set) var server: Server = .unknown
    private(set) var hasModel = false
    private(set) var modelSize: Int64?
    private(set) var hasDictation = false
    private(set) var microphone = MicrophoneRecorder.authorization
    private(set) var work: Work = .idle
    private(set) var problem: String?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Taille d'Ollama pour Mac (0.40, décembre 2026).
    static let ollamaSize: Int64 = 242_000_000
    private static let ollamaArchive = URL(string: "https://github.com/ollama/ollama/releases/latest/download/Ollama-darwin.zip")!
    /// Ollama, signé par son éditeur et validé par Apple.
    private static let ollamaSignature = "anchor apple generic and identifier \"com.electron.ollama\" and certificate leaf[subject.OU] = \"3MU9H2V9Y9\""

    var isReady: Bool { server == .running && hasModel && hasDictation }

    /// Au lancement : la fenêtre ne s'ouvre que s'il manque quelque chose.
    func checkAtLaunch(_ app: AppModel) async {
        self.app = app
        await refresh()
        if !isReady { isPresented = true }
    }

    func refresh() async {
        guard let app else { return }
        await app.refreshModels()
        microphone = MicrophoneRecorder.authorization
        hasDictation = app.isDictationModelDownloaded
        if app.isOllamaRunning {
            server = .running
            hasModel = app.isModelInstalled
        } else {
            // Un serveur sur un autre ordinateur ne s'installe pas d'ici.
            server = Self.ollamaApp == nil && Self.ollamaCommand == nil && isLocal ? .missing : .stopped
            hasModel = false
        }
        if !hasModel, modelSize == nil { modelSize = await OllamaModelSize.fetch(app.llmModel) }
    }

    private var isLocal: Bool {
        ["127.0.0.1", "localhost", "::1"].contains(app?.settings.ollamaBaseURL.host ?? "")
    }

    /// Assez de place pour le modèle, avec un peu de marge ?
    var lacksSpace: Bool {
        guard let modelSize, let free = Self.freeSpace else { return false }
        return free < modelSize + 2_000_000_000
    }

    static var freeSpace: Int64? {
        let values = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: Actions

    func installOllama() {
        run {
            self.work = .downloadingOllama(0)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Ollama-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let archive = folder.appendingPathComponent("Ollama.zip")
            try await FileDownload.run(Self.ollamaArchive, to: archive) { fraction in
                Task { @MainActor in
                    if case .downloadingOllama = self.work { self.work = .downloadingOllama(fraction) }
                }
            }
            try Task.checkCancellation()
            self.work = .installingOllama
            try await AppArchive.unzip(archive, into: folder)
            let new = folder.appendingPathComponent("Ollama.app", isDirectory: true)
            guard let requirement = AppArchive.requirement(Self.ollamaSignature), await AppArchive.satisfies(new, requirement) else {
                throw InstallError("Le fichier téléchargé n'est pas signé par Ollama : il n'a pas été installé. Installez Ollama depuis ollama.com.")
            }
            let destination = URL(fileURLWithPath: "/Applications/Ollama.app", isDirectory: true)
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.moveItem(at: new, to: destination)
            }
            try await self.launchOllama()
        }
    }

    func startOllama() {
        run { try await self.launchOllama() }
    }

    func downloadModel() {
        guard let app else { return }
        let provider = app.provider, model = app.llmModel
        run {
            self.work = .pulling(OllamaPullProgress(completed: 0, total: self.modelSize ?? 0, isVerifying: false))
            for try await progress in provider.pull(model) { self.work = .pulling(progress) }
            try Task.checkCancellation()
        }
    }

    func downloadDictation() {
        guard let app else { return }
        run {
            self.work = .loadingDictation
            try await app.dictation.loadModel()
        }
    }

    func requestMicrophone() {
        Task {
            _ = await MicrophoneRecorder.requestAuthorization()
            microphone = MicrophoneRecorder.authorization
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        work = .idle
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard work == .idle else { return }
        problem = nil
        task = Task {
            do {
                try await action()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            work = .idle
            await refresh()
        }
    }

    private func launchOllama() async throws {
        work = .startingOllama
        if let ollama = Self.ollamaApp {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: ollama, configuration: configuration)
        } else if let command = Self.ollamaCommand {
            let process = Process()
            process.executableURL = command
            process.arguments = ["serve"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }
        for _ in 0..<60 {
            await app?.refreshModels()
            if app?.isOllamaRunning == true { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw InstallError("Ollama ne répond pas encore. S'il affiche une fenêtre, suivez ses indications, puis cliquez sur « Vérifier à nouveau ».")
    }

    private static var ollamaApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama")
    }

    private static var ollamaCommand: URL? {
        ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"].first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

struct SetupView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let setup = app.setup
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(setup.isReady ? "Calliope est prête" : "Préparer Calliope").font(.title2.bold())
                    Text("Tout fonctionne sur ce Mac. Rien n'est téléchargé sans votre accord.").foregroundStyle(.secondary)
                }
            }

            row("Ollama", "Le programme qui fait fonctionner l'IA sur ce Mac.", isDone: setup.server == .running) {
                switch setup.server {
                case .unknown: ProgressView().controlSize(.small)
                case .running: EmptyView()
                case .stopped:
                    Button("Lancer Ollama") { setup.startOllama() }
                case .missing:
                    Button("Télécharger (\(size(SetupModel.ollamaSize)))") { setup.installOllama() }
                }
            }
            row("Modèle d'IA : \(app.llmModel)", modelDetail(setup), isDone: setup.hasModel) {
                if setup.server == .running, !setup.hasModel {
                    Button(setup.modelSize.map { "Télécharger (\(size($0)))" } ?? "Télécharger (plusieurs Go)") { setup.downloadModel() }
                        .disabled(setup.lacksSpace)
                }
            }
            row("Modèle de dictée", "Whisper, pour dicter dans Calliope et dans les autres apps.", isDone: setup.hasDictation) {
                if !setup.hasDictation {
                    Button("Télécharger (\(app.dictationModelSize))") { setup.downloadDictation() }
                }
            }
            row("Micro", "Pour la dictée.", isDone: setup.microphone == .authorized) {
                switch setup.microphone {
                case .authorized: EmptyView()
                case .notDetermined: Button("Autoriser…") { setup.requestMicrophone() }
                case .denied: Text("À autoriser dans Réglages Système › Confidentialité").font(.caption).foregroundStyle(.secondary)
                }
            }
            row("Accessibilité", "Pour la bulle dans Pronote, et pour dicter dans les autres apps.", isDone: app.accessibilityTrusted) {
                if !app.accessibilityTrusted { Button("Autoriser…") { app.requestAccessibility() } }
            }

            progress(setup)
            if let problem = setup.problem {
                Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Vérifier à nouveau") { Task { await setup.refresh() } }
                Spacer()
                Button(setup.isReady ? "Commencer" : "Plus tard") { setup.isPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
            // Les téléchargements continuent si l'on ferme la fenêtre.
            if setup.work != .idle {
                Text("Vous pouvez fermer cette fenêtre : le téléchargement continue. Pour la retrouver : menu Calliope › Vérifier l'installation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row<Action: View>(_ title: String, _ detail: String, isDone: Bool, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isDone ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            action().disabled(app.setup.work != .idle)
        }
    }

    private func modelDetail(_ setup: SetupModel) -> String {
        if setup.hasModel { return "Installé." }
        if setup.lacksSpace, let free = SetupModel.freeSpace {
            return "Pas assez de place sur le disque (\(size(free)) libres). Libérez de l'espace, ou choisissez un autre modèle dans Réglages › Modèle."
        }
        if setup.server != .running { return "À télécharger une fois Ollama lancé\(setup.modelSize.map { " (\(size($0)))" } ?? "")." }
        return "Choisi pour les \(app.system.memoryGB) Go de mémoire de ce Mac. Le téléchargement peut être long, il reprend s'il est interrompu."
    }

    @ViewBuilder
    private func progress(_ setup: SetupModel) -> some View {
        switch setup.work {
        case .idle:
            EmptyView()
        case let .downloadingOllama(fraction):
            bar("Téléchargement d'Ollama… \(Int(fraction * 100)) %", value: fraction, setup)
        case .installingOllama:
            bar("Installation d'Ollama…", value: nil, setup)
        case .startingOllama:
            bar("Lancement d'Ollama…", value: nil, setup)
        case let .pulling(progress):
            bar(progress.isVerifying ? "Vérification du modèle…"
                : "Téléchargement du modèle : \(size(progress.completed)) sur \(size(progress.total))",
                value: progress.isVerifying ? nil : progress.fraction, setup)
        case .loadingDictation:
            bar("Téléchargement et préparation du modèle de dictée (quelques minutes)…", value: nil, setup, canStop: false)
        }
    }

    private func bar(_ title: String, value: Double?, _ setup: SetupModel, canStop: Bool = true) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout)
                if let value { ProgressView(value: value) } else { ProgressView().progressViewStyle(.linear) }
            }
            if canStop { Button("Arrêter") { setup.stop() } }
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
#endif
