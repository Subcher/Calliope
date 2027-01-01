import Foundation
import Testing
@testable import LLMService

@Suite("Programme scolaire")
struct SchoolProgramTests {
    private func cycle4() throws -> SchoolProgram {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Programmes/cycle-4.md")
        return SchoolProgram(markdown: try String(contentsOf: file, encoding: .utf8))
    }

    @Test func nothingIsMissing() throws {
        let program = try cycle4()
        #expect(program.skills.count == 20)
        #expect(Set(program.skills.map(\.domain)).count == 4)
        #expect(program.questions.count == 16)
        #expect(Set(program.questions.map(\.theme)).count == 3)
        #expect(program.examples.count == 19)
        #expect(program.introduction.hasPrefix("L’enseignement des arts plastiques"))
        #expect(program.skills.last?.id == "4.5")
        #expect(program.skills.last?.text == "Prendre part au débat suscité par le fait artistique.")
        #expect(program.questions.first?.title == "La ressemblance")
        #expect(program.questions.allSatisfy { !$0.text.isEmpty && !$0.text.contains("{") && !$0.title.contains("*") })
    }

    @Test func linksAreValid() throws {
        let program = try cycle4()
        let ids = Set(program.questions.map(\.id))
        #expect(program.questions.allSatisfy { !$0.notions.isEmpty })
        #expect(program.examples.allSatisfy { !$0.questions.isEmpty && ids.isSuperset(of: $0.questions) })
        // Chaque questionnement a au moins un exemple, chaque notion au moins trois questionnements.
        #expect(ids == Set(program.examples.flatMap(\.questions)))
        for notion in ArtNotion.allCases { #expect(program.questions(for: notion, theme: "").count >= 3) }
    }

    @Test func themeComesFirst() throws {
        let program = try cycle4()
        #expect(program.questions(for: .matiere, theme: "Détournements d'objets du quotidien").first?.title == "L’objet comme matériau en art")
        #expect(program.questions(for: .couleur, theme: "").map(\.id) == ["1.1", "1.4", "2.3"])
    }

    @Test func correctionsKeepEverything() throws {
        let program = try cycle4()
        #expect(SchoolProgram(markdown: program.markdown) == program)
        var edited = program
        edited.skills[0].text = "Mon texte\nsur deux lignes"
        edited.skills[1].text = "  "
        edited.introduction = "## Début\nSuite"
        let saved = SchoolProgram(markdown: edited.restoringEmptyPassages(from: program).markdown)
        #expect(saved.skills[0].text == "Mon texte sur deux lignes")
        #expect(saved.skills[1] == program.skills[1])
        #expect(saved.introduction == "Début\nSuite")
        #expect(saved.questions == program.questions)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProgramStore(corrections: folder)
        #expect(store.load(cycle: 4) == program)
        #expect(store.load(cycle: 3) == nil)
        try store.save(saved, cycle: 4)
        #expect(store.isCorrected(cycle: 4))
        #expect(store.load(cycle: 4) == saved)
        try store.reset(cycle: 4)
        #expect(store.load(cycle: 4) == program)
    }

    @Test func planLinesAreRead() throws {
        let program = try cycle4()
        let plan = SequencePlan(answer: """
        Séance 1 : Ombres. Découvrir.
        **Programme 1 :** C1.2, C3.4, C9.9 ; Q1.1, Q3.1
        Séance 2 : Projeter. Programme 2 : compétences 2.1, 4.5 ; questionnements 2.3
        Séance 3 : Le programme de la fin.
        - Programme 3: C1.1, C1.2, C1.3, C1.4, C1.5
        """, program: program, offeredQuestions: ["1.1", "2.3"])
        #expect(plan.text == "Séance 1 : Ombres. Découvrir.\nSéance 2 : Projeter.\nSéance 3 : Le programme de la fin.")
        #expect(plan.choices[1] == ProgramChoice(skills: ["1.2", "3.4"], questions: ["1.1"]))
        #expect(plan.choices[2] == ProgramChoice(skills: ["2.1", "4.5"], questions: ["2.3"]))
        #expect(plan.choices[3]?.skills.count == 4)
        #expect(SequencePlan(answer: "Programme 1 : C1.1", program: nil).text == "Programme 1 : C1.1")
    }

    @Test func officialTextIsWritten() throws {
        let program = try cycle4()
        let choice = ProgramChoice(skills: ["4.5", "1.1"], questions: ["1.1"])
        let official = "- **Expérimenter, produire, créer** : \(program.skills[0].text)"
        let text = program.writing(choice, into: "## Situation\nA\n\n## Compétences visées\n### Pratique\nInventé\n\n## Matériel\nB")
        #expect(text.hasPrefix("## Situation\nA\n\n## Compétences visées\n\(official)\n"))
        #expect(text.hasSuffix("**Questionnement du programme** : La ressemblance\n\n## Matériel\nB"))
        #expect(!text.contains("Inventé"))
        #expect(program.writing(choice, into: text) == text)
        #expect(program.skills(citedIn: text) == ["1.1", "4.5"])
        let added = program.writing(choice, into: "## Situation\nA\n## Matériel\nB")
        #expect(added.hasPrefix("## Situation\nA\n\n## Compétences visées\n"))
        #expect(added.hasSuffix("\n\n## Matériel\nB"))
        #expect(program.writing(choice, into: "").hasPrefix("## Compétences visées"))
        #expect(program.writing(ProgramChoice(), into: "A") == "A")
    }

    @Test func promptsCarryTheProgram() throws {
        let program = try cycle4()
        var context = SeanceContext(cycle: 4, notion: "Matière", number: 1, count: 4, theme: "Objets détournés")
        var builder = PromptBuilder(library: repositoryTemplateLibrary(), context: context, references: ArtReference.defaults, program: program)
        let offered = program.offeredQuestions(selected: [], notion: "Matière", theme: context.theme)
        #expect(offered.count == 6)
        #expect(program.offeredQuestions(selected: ["3.1"], notion: "Matière", theme: "").map(\.id) == ["3.1"])
        #expect(program.offeredQuestions(selected: [], notion: "Corps", theme: "").count == 3)
        #expect(program.offeredQuestions(selected: [], notion: "Ma notion", theme: "").count == 16)
        let plan = try builder.buildPlan(sequence: context, notes: [], questions: offered, chosen: [2: ProgramChoice(skills: ["2.1"])], covered: ["C1.1"])
        let user = plan.messages[1].content
        for skill in program.skills { #expect(user.contains("- C\(skill.id) \(skill.text)")) }
        #expect(user.contains("séance 2, à garder : C2.1."))
        #expect(user.contains("l’inattendu.\n"))
        #expect(user.contains("Programme 1 : C1.1, C1.2 ; Q2.4"))
        // Le plan garde au moins la moitié des 8192 tokens pour la réflexion (environ 3 caractères par token).
        #expect(plan.messages.map(\.content.count).reduce(0, +) < 12_000)

        #expect(try builder.build(action: .structurer, selection: nil, document: "A").messages[0].content.contains(program.skills[19].text))
        #expect(try !builder.build(action: .raccourcir, selection: nil, document: "A").messages[0].content.contains("Programme officiel"))
        context.program = ProgramChoice(skills: ["1.1"], questions: ["2.4"])
        builder.context = context
        let system = try builder.buildSeance(plan: "Séance 1 : A", text: "").messages[0].content
        #expect(system.contains(program.skills[0].text))
        #expect(!system.contains(program.skills[19].text))
        #expect(system.contains("- Mise en scène et présentation d’objets"))
    }
}
