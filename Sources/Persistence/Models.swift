#if canImport(SwiftData)
import Foundation
import SwiftData
import CalliopeCore
import LevelService

/// Une séance : la version « maître » et ses variantes par groupe de niveau.
@Model
public final class Seance {
    public var id: UUID = UUID()
    public var title: String = "Nouvelle séance"
    /// Texte Markdown de la séance maître.
    public var content: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Variante.seance)
    public var variantes: [Variante] = []

    public init(title: String = "Nouvelle séance", content: String = "") {
        self.id = UUID()
        self.title = title
        self.content = content
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public func variante(for group: GroupeNiveau) -> Variante? {
        variantes.first { $0.groupe?.id == group.id }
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

    public init(seance: Seance, groupe: GroupeNiveau, content: String = "") {
        self.id = UUID()
        self.seance = seance
        self.groupe = groupe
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

public enum CalliopeStore {
    public static let schema = Schema([Seance.self, GroupeNiveau.self, Variante.self])

    /// Conteneur SwiftData stocké dans `~/Library/Application Support/Calliope/Calliope.store`.
    public static func makeContainer(paths: AppPaths = .standard, inMemory: Bool = false) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            try paths.ensureExists()
            configuration = ModelConfiguration(schema: schema, url: paths.root.appendingPathComponent("Calliope.store"))
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
#endif
