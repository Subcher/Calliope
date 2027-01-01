import Foundation

/// Emplacements des fichiers de l'application.
public struct AppPaths: Sendable {
    /// Dossier racine : `~/Library/Application Support/Calliope`.
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public static var standard: AppPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return AppPaths(root: base.appendingPathComponent("Calliope", isDirectory: true))
    }

    public var settingsFile: URL { root.appendingPathComponent("settings.json") }
    public var defaultTemplatesDirectory: URL { root.appendingPathComponent("Templates", isDirectory: true) }
    public var whisperModelsDirectory: URL { root.appendingPathComponent("WhisperModels", isDirectory: true) }
    /// Corrections apportées aux programmes scolaires.
    public var programsDirectory: URL { root.appendingPathComponent("Programmes", isDirectory: true) }
    /// Images ajoutées aux séances (référencées en `Images/…` dans le Markdown).
    public var imagesDirectory: URL { root.appendingPathComponent("Images", isDirectory: true) }

    public func ensureExists() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: Réglages

    public func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsFile),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return settings
    }

    public func save(_ settings: AppSettings) throws {
        try ensureExists()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: settingsFile, options: .atomic)
    }
}
