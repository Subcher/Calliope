#if os(macOS)
import SwiftUI
import SwiftData
import LLMService
import Persistence

extension SchoolProgram {
    /// Éléments d'une séance : ceux qui sont cochés, sinon les compétences citées dans son texte.
    func choice(for seance: Seance) -> ProgramChoice {
        let choice = seance.programChoice
        return choice.skills.isEmpty ? ProgramChoice(skills: skills(citedIn: seance.content), questions: choice.questions) : choice
    }

    /// Séquences du cycle où chaque élément est travaillé : « C1.2 » ou « Q2.1 » → notions.
    func coverage(in sequences: [SequenceCours], cycle: Int, except current: SequenceCours?) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for sequence in sequences where sequence.cycle == cycle && sequence.id != current?.id {
            var marks = Set<String>()
            for seance in sequence.seances {
                let choice = choice(for: seance)
                marks.formUnion(choice.skills.map { "C" + $0 })
                marks.formUnion(choice.questions.map { "Q" + $0 })
            }
            for mark in marks { result[mark, default: []].append(sequence.notion) }
        }
        return result
    }
}

/// Une case à cocher : un élément du programme, et les séquences où il est déjà travaillé.
private struct ProgramToggle: View {
    let title: String
    var detail: String = ""
    /// `nil` : aucune autre séquence à comparer.
    let covered: [String]?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let covered {
                    Text(covered.isEmpty ? "Pas encore travaillé au cycle" : "Déjà travaillé : " + covered.sorted().joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(covered.isEmpty ? Color.orange : Color.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
    }
}

private func membership(_ id: String, in ids: Binding<[String]>) -> Binding<Bool> {
    Binding(
        get: { ids.wrappedValue.contains(id) },
        set: { isOn in
            if isOn { ids.wrappedValue.append(id) } else { ids.wrappedValue.removeAll { $0 == id } }
        }
    )
}

/// Partie « Programme » de la page d'une séquence : questionnements proposés à l'IA.
struct SequenceProgramSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Query private var sequences: [SequenceCours]
    @Bindable var sequence: SequenceCours
    @State private var showsOthers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Programme").font(.headline)
                Spacer()
                if app.programs[sequence.cycle] != nil {
                    Button("Consulter le programme") { openWindow(id: ProgramWindow.id) }
                        .buttonStyle(.link)
                }
            }
            if let program = app.programs[sequence.cycle] {
                content(program)
            } else {
                Text("Le programme du cycle \(sequence.cycle) n'est pas encore dans Calliope. L'IA travaille sans lui.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func content(_ program: SchoolProgram) -> some View {
        let coverage = program.coverage(in: sequences, cycle: sequence.cycle, except: sequence)
        let suggested = program.offeredQuestions(selected: [], notion: sequence.notion, theme: sequence.theme)
        let others = program.questions.filter { question in !suggested.contains { $0.id == question.id } }
        Text("Cochez les questionnements à travailler. Si vous ne cochez rien, l'IA choisit parmi ceux de la notion. Elle associe aussi 2 à 4 compétences à chaque séance.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        ForEach(suggested) { row($0, coverage) }
        if !others.isEmpty {
            DisclosureGroup("Autres questionnements (\(others.count))", isExpanded: $showsOthers) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(others) { row($0, coverage) }
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Une case cochée ne doit pas rester cachée.
            .onAppear { showsOthers = others.contains { sequence.programQuestions.contains($0.id) } }
        }
    }

    private func row(_ question: SchoolProgram.Question, _ coverage: [String: [String]]) -> some View {
        ProgramToggle(
            title: question.title, detail: question.text,
            covered: coverage.isEmpty ? nil : coverage["Q" + question.id] ?? [],
            isOn: membership(question.id, in: $sequence.programQuestions)
        )
    }
}

/// Compétences et questionnements d'une séance, à vérifier ou à corriger.
struct SeanceProgramSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var sequences: [SequenceCours]
    let seance: Seance
    let program: SchoolProgram

    @State private var skills: [String]
    @State private var questions: [String]
    @State private var updatesText = true

    init(seance: Seance, program: SchoolProgram) {
        self.seance = seance
        self.program = program
        let choice = program.choice(for: seance)
        _skills = State(initialValue: choice.skills)
        _questions = State(initialValue: choice.questions)
    }

    var body: some View {
        let coverage = program.coverage(in: sequences, cycle: seance.sequence?.cycle ?? 4, except: seance.sequence)
        VStack(alignment: .leading, spacing: 12) {
            Text("Programme : \(seance.label)").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Compétences").font(.title3.bold())
                    ForEach(program.skills) { skill in
                        if skill.id.hasSuffix(".1") { Text(skill.domain).fontWeight(.semibold).padding(.top, 6) }
                        ProgramToggle(title: skill.text, covered: coverage.isEmpty ? nil : coverage["C" + skill.id] ?? [], isOn: membership(skill.id, in: $skills))
                    }
                    Text("Questionnements").font(.title3.bold()).padding(.top, 12)
                    ForEach(program.questions) { question in
                        ProgramToggle(title: question.title, covered: coverage.isEmpty ? nil : coverage["Q" + question.id] ?? [], isOn: membership(question.id, in: $questions))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
            if seance.hasText {
                Toggle("Mettre à jour « Compétences visées » dans le texte de la séance", isOn: $updatesText)
                    .disabled(skills.isEmpty)
            } else {
                Text("L'IA respectera ces choix quand elle écrira la séance.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Tout décocher") {
                    skills = []
                    questions = []
                }
                .help("L'IA choisira elle-même à la prochaine structuration")
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 680, height: 640)
    }

    private func save() {
        let choice = ProgramChoice(
            skills: program.skills.map(\.id).filter(skills.contains),
            questions: program.questions.map(\.id).filter(questions.contains)
        )
        seance.programChoice = choice
        if seance.hasText, updatesText {
            let text = program.writing(choice, into: seance.content)
            if text != seance.content { seance.replaceContent(with: text) }
        }
        try? context.save()
        dismiss()
    }
}

/// Fenêtre « Programme » : lecture, et corrections que les mises à jour ne remplacent pas.
struct ProgramWindow: View {
    static let id = "programme"

    @Environment(AppModel.self) private var app
    private let cycle = 4
    /// Copie en cours de correction ; `nil` = lecture.
    @State private var draft: SchoolProgram?
    @State private var confirmsReset = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            if let program = draft ?? app.programs[cycle] {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) { page(program) }
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(24)
                }
                Divider()
                footer(program)
            } else {
                ContentUnavailableView("Programme introuvable", systemImage: "book.closed", description: Text("Réinstallez Calliope pour le retrouver."))
            }
        }
        .frame(minWidth: 560, minHeight: 480)
        .confirmationDialog("Revenir au texte officiel ?", isPresented: $confirmsReset) {
            Button("Supprimer mes corrections", role: .destructive) { perform { try app.resetProgram(cycle: cycle) } }
        } message: {
            Text("Vos corrections du programme seront perdues. Vos séances ne changent pas.")
        }
    }

    @ViewBuilder
    private func page(_ program: SchoolProgram) -> some View {
        Text(program.title).font(.title.bold())
        if app.isProgramCorrected(cycle: cycle) {
            Text("Cette version contient vos corrections.").font(.callout).foregroundStyle(.orange)
        }
        Text("Introduction").font(.title2.bold()).padding(.top, 8)
        passage(program.introduction) { $0.introduction = $1 }

        Text("Compétences").font(.title2.bold()).padding(.top, 8)
        ForEach(program.skills.indices, id: \.self) { index in
            let skill = program.skills[index]
            if skill.id.hasSuffix(".1") { Text(skill.domain).font(.headline).padding(.top, 6) }
            passage(skill.text) { $0.skills[index].text = $1 }
        }

        Text("Questionnements").font(.title2.bold()).padding(.top, 8)
        ForEach(program.questions.indices, id: \.self) { index in
            let question = program.questions[index]
            if question.id.hasSuffix(".1") { Text(question.theme).font(.headline).padding(.top, 6) }
            VStack(alignment: .leading, spacing: 4) {
                if draft == nil {
                    Text(question.title).fontWeight(.semibold)
                } else {
                    TextField("Titre", text: binding(question.title) { $0.questions[index].title = $1 })
                }
                passage(question.text) { $0.questions[index].text = $1 }
                notions(question, index)
            }
        }

        Text("Exemples d'activités").font(.title2.bold()).padding(.top, 8)
        ForEach(program.examples.indices, id: \.self) { index in
            passage(program.examples[index].text) { $0.examples[index].text = $1 }
        }
    }

    @ViewBuilder
    private func passage(_ text: String, set: @escaping (inout SchoolProgram, String) -> Void) -> some View {
        if draft == nil {
            Text(LocalizedStringKey(text)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } else {
            TextField("", text: binding(text, set: set), axis: .vertical).textFieldStyle(.roundedBorder)
        }
    }

    private func binding(_ text: String, set: @escaping (inout SchoolProgram, String) -> Void) -> Binding<String> {
        Binding(
            get: { text },
            set: { value in
                guard var program = draft else { return }
                set(&program, value)
                draft = program
            }
        )
    }

    /// Notions qui font proposer ce questionnement.
    @ViewBuilder
    private func notions(_ question: SchoolProgram.Question, _ index: Int) -> some View {
        if draft == nil {
            Text("Proposé pour : " + question.notions.map(\.title).joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            HStack {
                ForEach(ArtNotion.allCases) { notion in
                    Toggle(notion.title, isOn: Binding(
                        get: { question.notions.contains(notion) },
                        set: { isOn in
                            guard var program = draft else { return }
                            if isOn { program.questions[index].notions.append(notion) } else { program.questions[index].notions.removeAll { $0 == notion } }
                            draft = program
                        }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
            .font(.caption)
        }
    }

    private func footer(_ program: SchoolProgram) -> some View {
        HStack {
            if let problem { Text(problem).foregroundStyle(.red).lineLimit(2) }
            Spacer()
            if draft == nil {
                if app.isProgramCorrected(cycle: cycle) { Button("Revenir au texte officiel…") { confirmsReset = true } }
                Button("Corriger…") { draft = program }
            } else {
                Button("Annuler") { draft = nil }
                Button("Enregistrer les corrections") {
                    perform {
                        try app.saveProgram(program, cycle: cycle)
                        draft = nil
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct ProgramCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Programme") {
            Button("Programme du cycle 4") { openWindow(id: ProgramWindow.id) }
        }
    }
}
#endif
