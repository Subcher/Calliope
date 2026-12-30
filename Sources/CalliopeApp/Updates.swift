#if os(macOS)
import AppKit
import Observation
import SwiftData
import SwiftUI
import CalliopeCore

/// Mise à jour de Calliope depuis GitHub : recherche automatique, installation sur demande.
@MainActor
@Observable
final class UpdateModel {
    enum Phase: Equatable {
        case idle, checking, upToDate
        case available(AppRelease)
        case downloading(AppRelease, Double)
        case installing(AppRelease)
        case failed(String, page: URL?)
    }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?

    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    private static var build: Int { info("CFBundleVersion").flatMap { Int($0) } ?? 0 }
    private static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    /// Recherche au lancement, puis une fois par jour tant que Calliope reste ouvert.
    func start(isEnabled: @escaping @MainActor () -> Bool) {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                if isEnabled() { self?.check(quietly: true) }
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    /// - Parameter quietly: sans message s'il n'y a rien de nouveau ou pas d'Internet.
    func check(quietly: Bool) {
        switch phase {
        case .checking, .downloading, .installing: return
        case .available where quietly: return
        default: break
        }
        if !quietly { phase = .checking }
        task = Task { [weak self] in
            let result: Phase
            do {
                var request = URLRequest(url: AppRelease.latestURL)
                request.timeoutInterval = 20
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.setValue("Calliope", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSessionHTTPClient().data(for: request)
                if response.statusCode == 404 {
                    result = .upToDate // rien de publié pour l'instant
                } else if response.statusCode == 200 {
                    let release = try AppRelease.parse(data)
                    result = release.flatMap { $0.build > Self.build ? .available($0) : nil } ?? .upToDate
                } else {
                    throw HTTPError.status(code: response.statusCode, body: "")
                }
            } catch {
                result = .failed("Recherche de mise à jour impossible : \(error.localizedDescription)", page: nil)
            }
            guard let self, !Task.isCancelled else { return }
            if case .available = result { self.phase = result } else if !quietly { self.phase = result }
        }
    }

    func dismiss() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    /// Télécharge, vérifie la signature, remplace l'app et la relance.
    func install(_ release: AppRelease, app: AppModel, store: ModelContext) {
        guard let requirement = AppArchive.ownRequirement() else {
            phase = .failed("La signature de Calliope est illisible. Installez la nouvelle version à la main.", page: release.page)
            return
        }
        let current = Bundle.main.bundleURL
        guard current.pathExtension == "app", !current.path.contains("/AppTranslocation/"), !current.path.hasPrefix("/Volumes/") else {
            phase = .failed("Glissez d'abord Calliope dans le dossier Applications, puis relancez-la depuis ce dossier.", page: nil)
            return
        }
        phase = .downloading(release, 0)
        task = Task { [weak self] in
            var folder: URL?
            defer { if let folder { try? FileManager.default.removeItem(at: folder) } }
            do {
                let temporary = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true)
                folder = temporary
                let archive = temporary.appendingPathComponent("Calliope.zip")
                try await FileDownload.run(release.archive, to: archive) { fraction in
                    Task { @MainActor in
                        guard let self, case .downloading = self.phase else { return }
                        self.phase = .downloading(release, fraction)
                    }
                }
                try Task.checkCancellation()
                self?.phase = .installing(release)
                let unpacked = temporary.appendingPathComponent("Nouvelle version", isDirectory: true)
                try await AppArchive.unzip(archive, into: unpacked)
                let new = unpacked.appendingPathComponent("Calliope.app", isDirectory: true)
                guard await AppArchive.satisfies(new, requirement) else {
                    throw InstallError("Cette version n'a pas la même signature que la vôtre : elle n'a pas été installée. Si vous avez compilé Calliope vous-même, installez une fois la version publiée à la main.")
                }
                // Pas de retour en arrière déguisé en mise à jour.
                let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
                guard (info?["CFBundleVersion"] as? String).flatMap({ Int($0) }) == release.build else {
                    throw InstallError("La version téléchargée n'est pas celle qui était annoncée : elle n'a pas été installée.")
                }
                // Le travail lancé pendant le téléchargement passe avant.
                while app.isBusy || app.dictation.phase != .idle { try await Task.sleep(for: .seconds(1)) }
                try Task.checkCancellation()
                try store.save()
                _ = try FileManager.default.replaceItemAt(current, withItemAt: new)
                try Self.relaunch(current)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed("Mise à jour impossible : \(error.localizedDescription)", page: release.page)
            }
        }
    }

    /// Un petit processus attend la fin de Calliope, puis rouvre la nouvelle version.
    private static func relaunch(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                             "calliope", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try process.run()
        NSApp.terminate(nil)
    }
}

/// Bandeau en bas de la fenêtre.
struct UpdateBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context

    var body: some View {
        let updates = app.updates
        if updates.phase != .idle {
            HStack(spacing: 10) {
                switch updates.phase {
                case .idle:
                    EmptyView()
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Recherche d'une mise à jour…")
                    Spacer()
                case .upToDate:
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                    Text("Calliope est à jour (version \(UpdateModel.version)).")
                    Spacer()
                    Button("OK") { updates.dismiss() }
                case let .available(release):
                    Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
                    Text("Calliope \(release.version) est disponible.")
                    Spacer()
                    Button("Nouveautés") { NSWorkspace.shared.open(release.page) }
                    Button("Plus tard") { updates.dismiss() }
                    Button("Installer et relancer") { updates.install(release, app: app, store: context) }
                        .buttonStyle(.borderedProminent)
                        .disabled(app.isBusy || app.dictation.phase != .idle)
                case let .downloading(release, fraction):
                    Text("Téléchargement de Calliope \(release.version)…")
                    ProgressView(value: fraction)
                    Button("Annuler") { updates.dismiss() }
                case let .installing(release):
                    ProgressView().controlSize(.small)
                    Text("Installation de Calliope \(release.version)… L'app va se relancer.")
                    Spacer()
                case let .failed(message, page):
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let page { Button("Page de téléchargement") { NSWorkspace.shared.open(page) } }
                    Button("OK") { updates.dismiss() }
                }
            }
            .font(.callout)
            .padding(10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }
}
#endif
