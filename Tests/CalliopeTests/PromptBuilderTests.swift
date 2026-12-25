import Foundation
import Testing
@testable import LLMService

@Suite("Construction des prompts")
struct PromptBuilderTests {
    let builder = PromptBuilder(library: repositoryTemplateLibrary())

    @Test func actionOnWholeDocument() throws {
        let document = "Idées : aquarelle, mouillé sur mouillé, ciel."
        let prompt = try builder.build(action: .structurer, selection: nil, document: document)

        #expect(prompt.messages.count == 2)
        #expect(prompt.messages[0].role == .system)
        #expect(prompt.messages[0].content.contains("arts plastiques"))
        #expect(prompt.messages[1].role == .user)
        #expect(prompt.messages[1].content.contains(document))
        #expect(prompt.messages[1].content.contains("la séance complète"))
        // Pas de sélection : le document n'est pas répété en contexte.
        #expect(!prompt.messages[1].content.contains("Pour contexte"))
        #expect(prompt.temperature == 0.4)
    }

    @Test func actionOnSelectionIncludesDocumentAsContext() throws {
        let document = "# Séance\n\nConsigne : peindre un ciel.\n\nMatériel : gouache."
        let prompt = try builder.build(action: .reformuler, selection: "  Consigne : peindre un ciel.  ", document: document)
        let user = prompt.messages[1].content
        #expect(user.contains("Consigne : peindre un ciel."))
        #expect(user.contains("un extrait de la séance"))
        #expect(user.contains("Matériel : gouache."))
    }

    @Test func blankSelectionMeansWholeDocument() throws {
        let prompt = try builder.build(action: .raccourcir, selection: "   \n", document: "Texte complet")
        #expect(prompt.messages[1].content.contains("la séance complète"))
    }

    @Test func longDocumentContextIsTruncated() throws {
        let small = PromptBuilder(library: repositoryTemplateLibrary(), maxDocumentCharacters: 50)
        let document = String(repeating: "abcdefghij", count: 20)
        let prompt = try small.build(action: .developper, selection: "abc", document: document)
        #expect(prompt.messages[1].content.contains("[…document tronqué…]"))
    }

    @Test func adaptationPromptContainsMasterAndGroup() throws {
        let prompt = try builder.buildAdaptation(
            master: "# Monotype\n\nConsigne : encrer une plaque.",
            groupName: "Groupe A",
            groupDescription: "Élèves en difficulté de lecture, consignes courtes."
        )
        let user = prompt.messages[1].content
        #expect(user.contains("Groupe A"))
        #expect(user.contains("Élèves en difficulté de lecture"))
        #expect(user.contains("Consigne : encrer une plaque."))
        #expect(user.contains("mêmes objectifs"))
    }

    @Test func requestCarriesModelAndOptions() throws {
        let prompt = try builder.build(action: .exercices, selection: nil, document: "Collage")
        let request = prompt.request(model: "gemma4:12b", contextLength: 8192)
        #expect(request.model == "gemma4:12b")
        #expect(request.contextLength == 8192)
        #expect(request.temperature == 0.8)
    }

    @Test func teacherRequestIsAdded() throws {
        let with = try builder.build(action: .structurer, selection: nil, document: "Collage", instruction: " Travail en groupe \n").messages[1].content
        #expect(with.contains("Collage"))
        #expect(with.hasSuffix("<<<\nTravail en groupe\n>>>"))
        let without = try builder.build(action: .structurer, selection: nil, document: "Collage", instruction: "  ").messages[1].content
        #expect(!without.contains("Demande de l'enseignant"))
        // Séance vide : la demande suffit.
        let empty = try builder.build(action: .structurer, selection: nil, document: "", instruction: "Une séance sur l'ombre").messages[1].content
        #expect(empty.contains("aucune note"))
    }

    @Test func missingTemplateIsReported() {
        let empty = PromptBuilder(library: TemplateLibrary())
        #expect(throws: TemplateError.notFound(id: "systeme")) {
            try empty.build(action: .structurer, selection: nil, document: "x")
        }
    }
}

@Suite("Références artistiques et éléments de mise en forme")
struct ArtReferenceTests {
    let soulages = ArtReference(notion: .lumiere, artist: "Pierre Soulages", title: "Outrenoir", date: "1979", notes: "Le noir\nreflète la lumière.")
    let klein = ArtReference(notion: .couleur, artist: "Yves Klein", title: "IKB 3", date: "1960")
    let serra = ArtReference(notion: .espace, artist: "Richard Serra", title: "La matière du temps", date: "2005")

    private func select(_ text: String, notion: String? = nil, mentionedOnly: Bool = false, max: Int = 3000) -> [ArtReference] {
        ArtReferenceSelector.select(from: [soulages, klein, serra], text: text, sequenceNotion: notion, mentionedOnly: mentionedOnly, maxCharacters: max)
    }

    @Test func nineNotions() {
        #expect(ArtNotion.allCases.count == 9)
        #expect(ArtNotion.geste.title(forCycle: 3) == "Corps")
        #expect(ArtNotion.geste.title(forCycle: 4) == "Geste")
    }

    @Test func picksWhatTheRequestNeeds() {
        #expect(select("Peindre un ciel.", notion: "La LUMIÈRE") == [soulages])
        // Cité dans le texte d'abord, puis la notion de la séquence.
        #expect(select("Observer un tableau de Klein.", notion: "Lumière") == [klein, soulages])
        #expect(select("Jouer avec les couleurs.") == [klein])
        // Aucun lien : tout le carnet, dans l'ordre, tant qu'il y a la place.
        #expect(select("Dessiner.") == [soulages, klein, serra])
        #expect(select("Dessiner.", max: 50).count == 1)
        #expect(ArtReferenceSelector.select(from: [], text: "x", sequenceNotion: "Forme").isEmpty)
    }

    @Test func rewritingOnlyUsesQuotedReferences() {
        #expect(select("Travailler la couleur.", notion: "Lumière", mentionedOnly: true).isEmpty)
        #expect(select("Comme Soulages, jouer avec le noir.", mentionedOnly: true) == [soulages])
    }

    @Test func promptsCarryReferencesAndElements() throws {
        let builder = PromptBuilder(
            library: repositoryTemplateLibrary(),
            context: SeanceContext(cycle: 4, notion: "Lumière", number: 1, count: 3),
            references: [soulages, klein]
        )
        let system = try builder.build(action: .structurer, selection: nil, document: "Dessiner.").messages[0].content
        #expect(system.contains("- [Lumière] Pierre Soulages, *Outrenoir*, 1979 : Le noir reflète la lumière."))
        #expect(!system.contains("Klein"))
        #expect(system.contains("> [!important]"))
        let adapted = try builder.buildAdaptation(master: "Dessiner.", groupName: "A", groupDescription: "B").messages[0].content
        #expect(!adapted.contains("Carnet"))
        #expect(adapted.contains("- [ ]"))
    }

    @Test func calloutHeadersAreJoined() {
        #expect(AIMarkdown.normalize("> [!important]\n> Dessinez.\n> Puis coupez.") == "> [!important] Dessinez.\n> Puis coupez.")
        #expect(AIMarkdown.normalize("> [!note] Déjà bien\n> suite") == "> [!note] Déjà bien\n> suite")
        #expect(AIMarkdown.normalize("> [!note]\n\nTexte") == "> [!note]\n\nTexte")
    }
}

@Suite("Structurer une séquence")
struct SequencePromptTests {
    let context = SeanceContext(cycle: 4, notion: "Lumière", number: 2, count: 3, theme: " L'ombre ", details: "Prévoir des lampes.")

    @Test func planThenSeance() throws {
        let builder = PromptBuilder(library: repositoryTemplateLibrary(), context: context, references: ArtReference.defaults)
        let plan = try builder.buildPlan(sequence: context, notes: [(number: 1, title: "Silhouettes", text: "Théâtre d'ombres")])
        let user = plan.messages[1].content
        #expect(user.contains("cycle 4 (5e, 4e, 3e)"))
        #expect(user.contains("Thème : L'ombre"))
        #expect(user.contains("Prévoir des lampes."))
        #expect(user.contains("Séance 1 : Silhouettes\nThéâtre d'ombres"))
        #expect(!user.contains("{{"))
        #expect(!plan.messages[0].content.contains("séance 2 sur 3"))
        #expect(plan.messages[0].content.contains("Outrenoir"))

        let seance = try builder.buildSeance(plan: "Séance 1 : A\nSéance 2 : B", text: " ")
        #expect(seance.messages[1].content.contains("Séance 2 : B"))
        #expect(seance.messages[1].content.contains("la séance 2 complète"))
        #expect(!seance.messages[1].content.contains("Notes de l'enseignant"))
        #expect(seance.messages[0].content.contains("Thème de la séquence : L'ombre"))
        #expect(seance.messages[0].content.contains("séance 2 sur 3"))
    }

    @Test func titleGoesToItsOwnField() {
        let (title, body) = AIMarkdown.splitTitle("# Séance 2 : **Ombres** portées\n\n## Matériel\nLampes")
        #expect(title == "Ombres portées")
        #expect(body == "## Matériel\nLampes")
        #expect(AIMarkdown.splitTitle("## Matériel").title == nil)
    }

    @Test func defaultReferencesCoverEveryNotion() {
        for notion in ArtNotion.allCases { #expect(ArtReference.defaults.filter { $0.notion == notion }.count >= 5) }
        #expect(Set(ArtReference.defaults.map { $0.artist + $0.title }).count == ArtReference.defaults.count)
        #expect(ArtReference.defaults.allSatisfy { !$0.artist.isEmpty && !$0.title.isEmpty && !$0.date.isEmpty && !$0.notes.isEmpty })
        // Toutes celles d'une notion tiennent dans une demande.
        for notion in ArtNotion.allCases {
            let selected = ArtReferenceSelector.select(from: ArtReference.defaults, text: "", sequenceNotion: notion.title)
            #expect(selected.count == ArtReference.defaults.filter { $0.notion == notion }.count)
        }
    }
}
