#if canImport(SwiftData)
import Foundation
import SwiftData
import CalliopeCore
import LevelService
import LLMService

/// Une séquence : une notion travaillée à un cycle, en plusieurs séances de 1 heure.
/// (« SequenceCours » : `Sequence` est déjà un type de Swift.)
@Model
public final class SequenceCours {
    public var id: UUID = UUID()
    public var notion: String = ""
    /// 3 ou 4.
    public var cycle: Int = 4
    public var theme: String = ""
    /// Tout ce que l'enseignant veut préciser : objectifs, œuvres, matériel, contraintes…
    public var details: String = ""
    /// Numéros des questionnements du programme cochés, séparés par des virgules.
    public var programQuestionList: String = ""
    public var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Seance.sequence)
    public var seances: [Seance] = []

    public init(notion: String, cycle: Int) {
        self.id = UUID()
        self.notion = notion
        self.cycle = cycle
        self.createdAt = Date()
    }

    public var programQuestions: [String] {
        get { programQuestionList.split(separator: ",").map(String.init) }
        set { programQuestionList = newValue.joined(separator: ",") }
    }

    public var orderedSeances: [Seance] {
        seances.sorted { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) }
    }

    /// Ajoute une séance à la fin (déjà existante, ou nouvelle si `seance` est `nil`).
    @discardableResult
    public func append(_ seance: Seance? = nil, in context: ModelContext) -> Seance {
        let added = seance ?? Seance(title: "")
        if seance == nil { context.insert(added) }
        added.position = (seances.map(\.position).max() ?? -1) + 1
        seances.append(added)
        return added
    }
}

/// Une séance : la version « maître » et ses variantes par groupe de niveau.
@Model
public final class Seance {
    public var id: UUID = UUID()
    public var title: String = "Nouvelle séance"
    /// Texte Markdown de la séance maître.
    public var content: String = ""
    /// Texte remplacé par « Structurer les séances », pour pouvoir y revenir.
    public var previousContent: String?
    /// Numéros des compétences et questionnements du programme, séparés par des virgules.
    public var programSkillList: String = ""
    public var programQuestionList: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    /// Ordre dans la séquence.
    public var position: Int = 0
    /// `nil` pour les séances créées avant les séquences.
    public var sequence: SequenceCours?

    @Relationship(deleteRule: .cascade, inverse: \Variante.seance)
    public var variantes: [Variante] = []

    public init(title: String = "Nouvelle séance", content: String = "") {
        self.id = UUID()
        self.title = title
        self.content = content
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var programChoice: ProgramChoice {
        get {
            ProgramChoice(
                skills: programSkillList.split(separator: ",").map(String.init),
                questions: programQuestionList.split(separator: ",").map(String.init)
            )
        }
        set {
            programSkillList = newValue.skills.joined(separator: ",")
            programQuestionList = newValue.questions.joined(separator: ",")
        }
    }

    public func variante(for group: GroupeNiveau) -> Variante? {
        variantes.first { $0.groupe?.id == group.id }
    }

    /// Numéro dans la séquence (à partir de 1).
    public var number: Int? {
        guard let index = sequence?.orderedSeances.firstIndex(where: { $0.id == id }) else { return nil }
        return index + 1
    }

    /// « Séance 2 – Le portrait au fusain ».
    public var label: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number else { return name.isEmpty ? "Sans titre" : name }
        return name.isEmpty ? "Séance \(number)" : "Séance \(number) – \(name)"
    }

    public var context: SeanceContext? {
        guard let sequence, let number else { return nil }
        return SeanceContext(cycle: sequence.cycle, notion: sequence.notion, number: number, count: sequence.seances.count,
                             theme: sequence.theme, details: sequence.details, program: programChoice)
    }

    /// Remplace le texte en gardant l'ancien.
    public func replaceContent(with text: String) {
        previousContent = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : content
        content = text
        updatedAt = Date()
    }

    /// Revient au texte d'avant ; le texte actuel prend sa place, pour pouvoir changer d'avis.
    public func restorePreviousContent() {
        guard let previousContent else { return }
        replaceContent(with: previousContent)
    }
}

/// Un groupe de niveau : un nom et une description libre.
@Model
public final class GroupeNiveau {
    public var id: UUID = UUID()
    public var name: String = ""
    /// Description libre du niveau (« Élèves en difficulté de lecture, consignes courtes… »).
    public var levelDescription: String = ""
    public var sortIndex: Int = 0
    public var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Variante.groupe)
    public var variantes: [Variante] = []

    public init(name: String, levelDescription: String = "", sortIndex: Int = 0) {
        self.id = UUID()
        self.name = name
        self.levelDescription = levelDescription
        self.sortIndex = sortIndex
        self.createdAt = Date()
    }

    public var asDescription: LevelGroupDescription {
        LevelGroupDescription(id: id, name: name, description: levelDescription)
    }
}

/// Variante d'une séance pour un groupe.
@Model
public final class Variante {
    public var id: UUID = UUID()
    public var content: String = ""
    public var updatedAt: Date = Date()
    public var generatedAt: Date?
    /// Empreinte (hex) du maître au moment de la génération.
    public var masterFingerprintHex: String?
    /// Empreinte (hex) du texte tel que généré, pour détecter les retouches manuelles.
    public var generatedFingerprintHex: String?

    public var seance: Seance?
    public var groupe: GroupeNiveau?

    /// À insérer dans le contexte avant de la relier à sa séance et à son groupe.
    public init(content: String = "") {
        self.id = UUID()
        self.content = content
        self.updatedAt = Date()
    }

    public var snapshot: VariantSnapshot {
        VariantSnapshot(
            content: content,
            masterFingerprintAtGeneration: masterFingerprintHex.flatMap(ContentFingerprint.init(hex:)),
            generatedFingerprint: generatedFingerprintHex.flatMap(ContentFingerprint.init(hex:))
        )
    }

    /// Enregistre le résultat d'une génération.
    public func apply(_ generated: GeneratedVariant) {
        content = generated.content
        masterFingerprintHex = generated.masterFingerprint.description
        generatedFingerprintHex = generated.generatedFingerprint.description
        generatedAt = Date()
        updatedAt = Date()
    }
}

/// Une référence artistique du carnet de l'enseignant, classée sous une notion.
@Model
public final class ReferenceArtistique {
    public var id: UUID = UUID()
    /// Valeur de `ArtNotion`.
    public var notionID: String = ""
    public var artist: String = ""
    public var title: String = ""
    public var date: String = ""
    public var notes: String = ""
    public var createdAt: Date = Date()

    public init(notion: ArtNotion) {
        self.id = UUID()
        self.notionID = notion.rawValue
        self.createdAt = Date()
    }

    public var notion: ArtNotion? { ArtNotion(rawValue: notionID) }

    public var isEmpty: Bool {
        (artist + title + date + notes).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Ajoute une seule fois les références de base. Supprimées, elles ne reviennent pas.
    public static func seedDefaults(in context: ModelContext) {
        let key = "referencesDeBaseAjoutees"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        func name(_ reference: ArtReference) -> String { (reference.artist + "|" + reference.title).lowercased() }
        let known = Set(notebook(in: context).map(name))
        let now = Date()
        for (index, reference) in ArtReference.defaults.enumerated() where !known.contains(name(reference)) {
            let item = ReferenceArtistique(notion: reference.notion)
            item.artist = reference.artist
            item.title = reference.title
            item.date = reference.date
            item.notes = reference.notes
            // Garde l'ordre de la liste.
            item.createdAt = now.addingTimeInterval(Double(index) / 1000)
            context.insert(item)
        }
        do {
            try context.save()
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            NSLog("Calliope : références de base non ajoutées : \(error.localizedDescription)")
        }
    }

    /// Tout le carnet, sous une forme que l'on peut donner à l'IA.
    public static func notebook(in context: ModelContext) -> [ArtReference] {
        let descriptor = FetchDescriptor<ReferenceArtistique>(sortBy: [SortDescriptor(\.createdAt)])
        return ((try? context.fetch(descriptor)) ?? []).compactMap { item in
            item.notion.map { ArtReference(notion: $0, artist: item.artist, title: item.title, date: item.date, notes: item.notes) }
        }
    }
}

/// Une catégorie de remarques de bulletin (« En progrès », « Bavardages »…).
@Model
public final class CategorieRemarques {
    public var id: UUID = UUID()
    public var name: String = ""
    /// Une remarque par ligne.
    public var text: String = ""
    public var sortIndex: Int = 0
    public var createdAt: Date = Date()

    public init(name: String, sortIndex: Int = 0) {
        self.id = UUID()
        self.name = name
        self.sortIndex = sortIndex
        self.createdAt = Date()
    }

    public var remarks: [ReportRemark] { ReportRemark.parse(text, category: name) }

    public static func allRemarks(in context: ModelContext) -> [ReportRemark] {
        let descriptor = FetchDescriptor<CategorieRemarques>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        return ((try? context.fetch(descriptor)) ?? []).flatMap(\.remarks)
    }

    /// Première ouverture : des catégories vides, à remplir. Supprimées, elles ne reviennent pas.
    public static func seedDefaults(in context: ModelContext) {
        let key = "categoriesDeRemarquesInitialisees"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard (try? context.fetchCount(FetchDescriptor<CategorieRemarques>())) == 0 else { return }
        let names = ["Très bon travail", "Travail satisfaisant", "En progrès", "Manque d'investissement", "Bavardages"]
        for (index, name) in names.enumerated() {
            context.insert(CategorieRemarques(name: name, sortIndex: index))
        }
        try? context.save()
    }
}

public enum CalliopeStore {
    public static let schema = Schema([SequenceCours.self, Seance.self, GroupeNiveau.self, Variante.self, ReferenceArtistique.self, CategorieRemarques.self])

    /// Conteneur SwiftData stocké dans `~/Library/Application Support/Calliope/Calliope.store`.
    public static func makeContainer(paths: AppPaths = .standard, inMemory: Bool = false) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            try paths.ensureExists()
            backUpBeforeSequences(paths)
            configuration = ModelConfiguration(schema: schema, url: paths.root.appendingPathComponent("Calliope.store"))
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// L'ajout des séquences modifie la base : on en garde une copie, une seule fois, avant de l'ouvrir.
    private static func backUpBeforeSequences(_ paths: AppPaths) {
        let fm = FileManager.default
        let backup = paths.root.appendingPathComponent("Sauvegarde avant séquences", isDirectory: true)
        guard fm.fileExists(atPath: paths.root.appendingPathComponent("Calliope.store").path),
              !fm.fileExists(atPath: backup.path)
        else { return }
        do {
            try fm.createDirectory(at: backup, withIntermediateDirectories: true)
            for name in ["Calliope.store", "Calliope.store-wal", "Calliope.store-shm"] {
                let file = paths.root.appendingPathComponent(name)
                if fm.fileExists(atPath: file.path) { try fm.copyItem(at: file, to: backup.appendingPathComponent(name)) }
            }
        } catch {
            NSLog("Calliope : sauvegarde de la base impossible : \(error.localizedDescription)")
        }
    }
}
#endif
