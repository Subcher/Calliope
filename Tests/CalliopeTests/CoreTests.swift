import Foundation
import Testing
@testable import CalliopeCore

@Suite("Réglages, RAM et export")
struct CoreTests {
    @Test func memoryTiers() {
        let gb: UInt64 = 1_073_741_824
        #expect(SystemInfo(physicalMemoryBytes: 8 * gb).memoryTier == .small)
        #expect(SystemInfo(physicalMemoryBytes: 16 * gb).memoryTier == .medium)
        #expect(SystemInfo(physicalMemoryBytes: 24 * gb).memoryTier == .large)
        #expect(SystemInfo(physicalMemoryBytes: 32 * gb).memoryTier == .large)
        #expect(SystemInfo(physicalMemoryBytes: 48 * gb).memoryTier == .xlarge)
        #expect(SystemInfo(physicalMemoryBytes: 16 * gb).memoryGB == 16)
        #expect(SystemInfo.current.physicalMemoryBytes > 0)
    }

    @Test func effectiveModelsFollowSettingsThenRecommendation() {
        let small = SystemInfo(physicalMemoryBytes: 8 * 1_073_741_824)
        let large = SystemInfo(physicalMemoryBytes: 32 * 1_073_741_824)
        var settings = AppSettings()
        #expect(settings.effectiveLLMModel(for: large) == ModelRecommendation.forTier(.large).llmModel)
        #expect(settings.effectiveWhisperUnloadDelay(for: small) == 120)
        #expect(settings.effectiveWhisperUnloadDelay(for: large) == nil)
        // 16 Go (machine de développement) : Whisper reste chargé, son rechargement prend ≈ 13 s.
        #expect(settings.effectiveWhisperUnloadDelay(for: SystemInfo(physicalMemoryBytes: 16 * 1_073_741_824)) == nil)

        settings.llmModel = "mon-modele:7b"
        settings.whisperUnloadAfterSeconds = 0
        #expect(settings.effectiveLLMModel(for: large) == "mon-modele:7b")
        #expect(settings.effectiveWhisperUnloadDelay(for: small) == nil) // 0 = jamais
    }

    @Test func settingsRoundTripAndTolerateMissingKeys() throws {
        var settings = AppSettings()
        settings.llmModel = "gemma4:12b"
        settings.searchMaxResults = 3
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == settings)

        let partial = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"llmModel":"x"}"#.utf8))
        #expect(partial.editorFont == "system")
        #expect(partial.llmModel == "x")
        #expect(partial.whisperLanguage == "fr")
        #expect(partial.whisperVocabulary.contains("linogravure"))
    }

    @Test func settingsPersistOnDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("calliope-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        #expect(paths.loadSettings() == AppSettings())
        var settings = AppSettings()
        settings.dictationHotkeyEnabled = false
        try paths.save(settings)
        #expect(paths.loadSettings().dictationHotkeyEnabled == false)
    }

    @Test func fingerprintIsStableAndNormalized() {
        let a = ContentFingerprint("Bonjour\r\nle monde  \n")
        let b = ContentFingerprint("Bonjour\nle monde")
        #expect(a == b)
        #expect(a != ContentFingerprint("Bonjour le monde"))
        #expect(ContentFingerprint(hex: a.description) == a)
        #expect(a.description.count == 16)
        // Valeur figée : l'empreinte ne doit pas changer d'une version à l'autre (elle est stockée).
        #expect(ContentFingerprint("").description == "cbf29ce484222325")
    }

    @Test func markdownExport() {
        let export = SessionExport(
            title: "Monotype",
            master: "## Consigne\nEncrer la plaque.",
            variants: [.init(groupName: "Groupe A", groupDescription: "Lecture difficile\nModèles visuels", content: "## Consigne\nEncre.\n\n```\n# pas un titre\n```")]
        )
        let markdown = MarkdownExporter.render(export)
        #expect(markdown.hasPrefix("# Monotype\n\n## Consigne"))
        #expect(markdown.contains("## Variante : Groupe A"))
        #expect(markdown.contains("> Lecture difficile\n> Modèles visuels"))
        #expect(markdown.contains("### Consigne\nEncre."))
        #expect(markdown.contains("```\n# pas un titre\n```"))

        let withTitle = MarkdownExporter.render(SessionExport(title: "X", master: "# Déjà titré\nTexte"), includeVariants: false)
        #expect(withTitle == "# Déjà titré\nTexte\n")
    }

    @Test func exportFileName() {
        #expect(MarkdownExporter.fileName(for: "Séance 3 : Kandinsky & les cercles") == "Seance-3-Kandinsky-les-cercles.md")
        #expect(MarkdownExporter.fileName(for: "   ") == "seance.md")
    }
}
