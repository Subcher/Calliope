import Foundation

/// Ensemble de templates chargés, indexés par identifiant.
public struct TemplateLibrary: Sendable, Equatable {
    public private(set) var templates: [String: PromptTemplate]
    /// Fichiers qui n'ont pas pu être lus (affichés dans les réglages pour aider à corriger).
    public private(set) var problems: [String: String]

    public init(templates: [PromptTemplate] = [], problems: [String: String] = [:]) {
        self.templates = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.problems = problems
    }

    public func template(_ id: String) throws -> PromptTemplate {
        guard let template = templates[id] else {
            if let problem = problems[id] { throw TemplateError.unreadable(id: id, message: problem) }
            throw TemplateError.notFound(id: id)
        }
        return template
    }
}

/// Lit les templates depuis un dossier de fichiers `.md` / `.txt` modifiables.
///
/// Au premier lancement, les templates par défaut (livrés dans `Templates/` du dépôt et copiés
/// dans l'app) sont recopiés dans le dossier utilisateur. Un fichier déjà présent n'est
/// **jamais** écrasé : les modifications de l'utilisateur sont préservées.
public struct TemplateStore: Sendable {
    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Charge tous les templates du dossier. Les fichiers invalides sont listés dans `problems`.
    public func load() -> TemplateLibrary {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return TemplateLibrary()
        }
        var templates: [PromptTemplate] = []
        var problems: [String: String] = [:]
        for file in files where Self.isTemplateFile(file) {
            let id = file.deletingPathExtension().lastPathComponent
            do {
                let source = try String(contentsOf: file, encoding: .utf8)
                templates.append(try PromptTemplate.parse(id: id, source: source))
            } catch {
                problems[id] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
        return TemplateLibrary(templates: templates, problems: problems)
    }

    /// Fichiers `.md`/`.txt` dont le nom ne commence pas par `_` (réservé à la documentation).
    static func isTemplateFile(_ url: URL) -> Bool {
        ["md", "txt"].contains(url.pathExtension.lowercased()) && !url.lastPathComponent.hasPrefix("_")
    }

    /// Copie les templates par défaut manquants. Renvoie les identifiants ajoutés.
    @discardableResult
    public func seedMissingTemplates(from seedDirectory: URL) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var added: [String] = []
        let seeds = try fm.contentsOfDirectory(at: seedDirectory, includingPropertiesForKeys: nil)
        for seed in seeds where ["md", "txt"].contains(seed.pathExtension.lowercased()) {
            let destination = directory.appendingPathComponent(seed.lastPathComponent)
            if !fm.fileExists(atPath: destination.path) {
                try fm.copyItem(at: seed, to: destination)
                added.append(seed.deletingPathExtension().lastPathComponent)
            }
        }
        return added.sorted()
    }

    /// Trouve le dossier des templates par défaut :
    /// 1. variable d'environnement `CALLIOPE_TEMPLATES_SEED` ;
    /// 2. `Calliope.app/Contents/Resources/Templates` (copié par `Scripts/make-app.sh`) ;
    /// 3. dossier `Templates/` du dépôt (lancement de développement avec `swift run`).
    public static func defaultSeedDirectory(sourceFile: String = #filePath) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CALLIOPE_TEMPLATES_SEED"] {
            candidates.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Templates", isDirectory: true))
        }
        // Sources/LLMService/TemplateStore.swift → racine du dépôt.
        let repoRoot = URL(fileURLWithPath: sourceFile)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(repoRoot.appendingPathComponent("Templates", isDirectory: true))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("systeme.md").path) }
    }
}
