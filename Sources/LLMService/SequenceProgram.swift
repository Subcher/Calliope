import Foundation

/// Éléments du programme travaillés dans une séance, par numéro (« 1.2 »).
public struct ProgramChoice: Sendable, Equatable {
    public var skills: [String]
    public var questions: [String]

    public init(skills: [String] = [], questions: [String] = []) {
        self.skills = skills
        self.questions = questions
    }

    public var isEmpty: Bool { skills.isEmpty && questions.isEmpty }

    /// Ce que l'enseignant a choisi est gardé ; l'IA ne remplit que ce qui est vide.
    public func completed(by other: ProgramChoice) -> ProgramChoice {
        ProgramChoice(skills: skills.isEmpty ? other.skills : skills, questions: questions.isEmpty ? other.questions : questions)
    }
}

/// Le plan écrit par l'IA, séparé des lignes « Programme 2 : C1.2, C3.4 ; Q2.1 ».
public struct SequencePlan: Sendable, Equatable {
    public var text: String
    /// Par numéro de séance. Les numéros qui n'existent pas dans le programme sont écartés.
    public var choices: [Int: ProgramChoice] = [:]

    public init(answer: String, program: SchoolProgram?, offeredQuestions: [String] = []) {
        guard let program else {
            text = answer
            return
        }
        let skills = Set(program.skills.map(\.id)), questions = Set(offeredQuestions)
        var kept: [String] = []
        for line in answer.components(separatedBy: "\n") {
            // Parfois à la fin de la ligne de la séance plutôt que dessous.
            guard let mark = line.range(of: #"[*_ \t>-]*Programme[ \t]+\d+[*_ \t]*:"#, options: [.regularExpression, .caseInsensitive]),
                  let number = Int(line[mark].filter(\.isNumber))
            else {
                kept.append(line)
                continue
            }
            let before = line[..<mark.lowerBound].trimmingCharacters(in: .whitespaces)
            if !before.isEmpty { kept.append(before) }
            var choice = choices[number] ?? ProgramChoice()
            for (kind, id) in Self.ids(in: String(line[mark.upperBound...])) {
                if kind == "c", skills.contains(id), !choice.skills.contains(id), choice.skills.count < 4 { choice.skills.append(id) }
                if kind == "q", questions.contains(id), !choice.questions.contains(id), choice.questions.count < 2 { choice.questions.append(id) }
            }
            choices[number] = choice
        }
        text = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// « C1.2, 3.4 ; Q2.1 » → c 1.2, c 3.4, q 2.1. Sans lettre, celle d'avant est gardée.
    private static func ids(in text: String) -> [(kind: Character, id: String)] {
        var result: [(Character, String)] = []
        var kind: Character = "c"
        var rest = text.lowercased()[...]
        while let match = rest.range(of: #"([cq][a-zé]*[ \t:]*)?\d+\.\d+"#, options: .regularExpression) {
            let found = rest[match]
            if let first = found.first, first.isLetter { kind = first }
            result.append((kind, String(found.drop { !$0.isNumber })))
            rest = rest[match.upperBound...]
        }
        return result
    }
}

extension SchoolProgram {
    /// L'essentiel de l'introduction du cycle 4, pour ne pas envoyer deux pages à chaque demande.
    static let principles = """
    L'enseignement part toujours de la pratique plastique, fait interagir action et réflexion, et relie \
    les productions des élèves aux œuvres. Il varie les champs de pratique (bidimensionnel, \
    tridimensionnel, image fixe et animée, création numérique) et encourage la démarche de projet : \
    désir, intentions et initiatives des élèves.
    """

    /// Questionnements proposés à l'IA : ceux que l'enseignant a cochés, sinon ceux de la notion.
    public func offeredQuestions(selected: [String], notion: String, theme: String) -> [Question] {
        let chosen = questions.filter { selected.contains($0.id) }
        if !chosen.isEmpty { return chosen }
        let known = ArtNotion.allCases.first { [$0.title(forCycle: 3), $0.title(forCycle: 4)].contains(notion) }
        return questions(for: known, theme: known == nil ? notion + " " + theme : theme)
    }

    /// Demande ajoutée à celle du plan. Ce n'est pas dans le template : ceux que l'enseignant a déjà
    /// personnalisés en profitent aussi.
    func planText(offered: [Question], chosen: [Int: ProgramChoice], covered: Set<String>, count: Int) -> String {
        func note(_ mark: String) -> String { !covered.isEmpty && !covered.contains(mark) ? " [pas encore travaillé]" : "" }
        var lines = ["Programme officiel à respecter. \(Self.principles)", "", "Compétences (C) :"]
        var domain = ""
        for skill in skills {
            if skill.domain != domain {
                domain = skill.domain
                lines.append("\(domain) :")
            }
            lines.append("- C\(skill.id) \(skill.text)\(note("C" + skill.id))")
        }
        lines += ["", "Questionnements (Q) :"]
        // Au-delà de six, le titre suffit : la place est comptée pour un modèle local.
        for (index, question) in offered.enumerated() {
            lines.append("- Q\(question.id) \(question.title)\(index < 6 ? " : " + question.text : "")\(note("Q" + question.id))")
        }
        lines += ["", """
        Chaque séance travaille 2 à 4 de ces compétences et 1 ou 2 de ces questionnements : choisis ceux \
        que les élèves travaillent vraiment dans la séance. Sur l'ensemble de la séquence, varie les quatre \
        domaines de compétences.
        """]
        if !covered.isEmpty { lines.append("À pertinence égale, préfère ce qui n'a pas encore été travaillé.") }
        for (number, choice) in chosen.sorted(by: { $0.key < $1.key }) where !choice.isEmpty {
            lines.append("L'enseignant a déjà choisi pour la séance \(number), à garder : \(Self.codes(choice)).")
        }
        let example = Self.codes(ProgramChoice(skills: Array(skills.map(\.id).prefix(2)), questions: Array(offered.map(\.id).prefix(1))))
        lines += ["", """
        Seul ajout à la forme de réponse demandée plus haut : sous la ligne de chaque séance, écris une ligne \
        avec les numéros choisis, sans recopier leur texte. Il y a donc \(count) ligne(s) « Programme ». Exemple de forme :
        Programme 1 : \(example)
        """]
        return lines.joined(separator: "\n")
    }

    private static func codes(_ choice: ProgramChoice) -> String {
        [choice.skills.map { "C" + $0 }, choice.questions.map { "Q" + $0 }]
            .filter { !$0.isEmpty }.map { $0.joined(separator: ", ") }.joined(separator: " ; ")
    }

    /// Éléments d'une séance, ajoutés au prompt système quand l'IA la rédige.
    func seanceText(_ choice: ProgramChoice, maxExamples: Int = 1200) -> String {
        var parts = ["Programme officiel. \(Self.principles)"]
        if let section = skillLines(choice.skills) {
            parts.append("""
            Compétences travaillées dans cette séance. La séance doit vraiment les faire travailler, et les \
            critères de réussite s'y rapportent. Recopie-les mot pour mot sous « Compétences visées », sans en \
            ajouter d'autres :
            \(section)
            """)
        }
        let chosen = questions.filter { choice.questions.contains($0.id) }
        if !chosen.isEmpty {
            parts.append("Questionnements abordés :\n" + chosen.map { "- \($0.title) : \($0.text)" }.joined(separator: "\n"))
            var remaining = maxExamples
            let ideas = examples.filter { !Set($0.questions).isDisjoint(with: choice.questions) }.filter { example in
                guard example.text.count <= remaining else { return false }
                remaining -= example.text.count
                return true
            }
            if !ideas.isEmpty {
                parts.append("Exemples d'activités du programme, comme pistes et sans obligation :\n" + ideas.map { "- " + $0.text }.joined(separator: "\n"))
            }
        }
        return parts.joined(separator: "\n\n")
    }

    /// Pour structurer une séance dont les compétences ne sont pas encore choisies.
    func allSkillsText() -> String {
        """
        Programme officiel. \(Self.principles)

        Sous « Compétences visées », recopie mot pour mot 2 à 4 des compétences ci-dessous, celles que la \
        séance fait vraiment travailler, et aucune autre :
        \(skillLines(skills.map(\.id)) ?? "")
        """
    }

    private func skillLines(_ ids: [String]) -> String? {
        let chosen = skills.filter { ids.contains($0.id) }
        return chosen.isEmpty ? nil : chosen.map { "- **\($0.domain)** : \($0.text)" }.joined(separator: "\n")
    }

    /// Compétences dont le texte officiel figure dans une séance.
    public func skills(citedIn text: String) -> [String] {
        skills.filter { !$0.text.isEmpty && text.contains($0.text) }.map(\.id)
    }

    /// Écrit le texte officiel sous « Compétences visées », à la place de ce qui s'y trouve. Sans ce
    /// titre, la partie est ajoutée après la première.
    public func writing(_ choice: ProgramChoice, into text: String) -> String {
        guard var section = skillLines(choice.skills) else { return text }
        let titles = questions.filter { choice.questions.contains($0.id) }.map(\.title)
        if !titles.isEmpty { section += "\n\n**Questionnement du programme** : " + titles.joined(separator: " ; ") }

        var lines = text.components(separatedBy: "\n")
        var headings: [(line: Int, level: Int, name: String)] = []
        var isCode = false
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("```") { isCode.toggle() }
            let level = line.prefix { $0 == "#" }.count
            guard !isCode, (1...6).contains(level), line.dropFirst(level).first == " " else { continue }
            let name = line.dropFirst(level).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            headings.append((index, level, name))
        }
        if let index = headings.firstIndex(where: { $0.level > 1 && $0.name.contains("competence") }) {
            let heading = headings[index]
            let end = headings[(index + 1)...].first { $0.level <= heading.level }?.line ?? lines.count
            lines.replaceSubrange((heading.line + 1)..<end, with: [section, ""])
        } else {
            let parts = headings.filter { $0.level == 2 }
            let position = parts.count > 1 ? parts[1].line : lines.count
            let needsSpace = position > 0 && !lines[position - 1].trimmingCharacters(in: .whitespaces).isEmpty
            lines.insert(contentsOf: (needsSpace ? [""] : []) + ["## Compétences visées", section, ""], at: position)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Corrections de l'enseignant

    /// Le programme au format de `Programmes/cycle-N.md`.
    public var markdown: String {
        func oneLine(_ text: String) -> String {
            text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        }
        // Un titre dans l'introduction serait lu comme le début d'une autre partie.
        let intro = introduction.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") ? String($0.drop { $0 == "#" || $0 == " " }) : $0 }
            .joined(separator: "\n")
        var lines = ["# " + oneLine(title), "", "## Introduction", "", intro, "", "## Compétences"]
        var heading: String?
        for skill in skills {
            if skill.domain != heading { lines += ["", "### " + skill.domain] }
            heading = skill.domain
            lines.append("- " + oneLine(skill.text))
        }
        lines += ["", "## Questionnements"]
        for major in Self.unique(questions.map { Self.major($0.id) }) {
            let group = questions.filter { Self.major($0.id) == major }
            lines += ["", "### " + (group.first?.theme ?? "")]
            lines += group.map { "- **\(oneLine($0.title))** : \(oneLine($0.text)) {\($0.notions.map(\.rawValue).joined(separator: ", "))}" }
            // Un exemple est rangé sous le thème de son premier questionnement.
            let ideas = examples.filter { Self.major($0.questions.first ?? "") == major }
            if !ideas.isEmpty { lines += ["", "#### Exemples"] + ideas.map { "- \(oneLine($0.text)) {\($0.questions.joined(separator: ", "))}" } }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Un passage vidé reprend son texte d'origine : les numéros suivants se décaleraient.
    public func restoringEmptyPassages(from original: SchoolProgram) -> SchoolProgram {
        func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var result = self
        if isBlank(result.introduction) { result.introduction = original.introduction }
        for (index, skill) in zip(skills.indices, original.skills) where isBlank(result.skills[index].text) {
            result.skills[index].text = skill.text
        }
        for (index, question) in zip(questions.indices, original.questions) {
            if isBlank(result.questions[index].title) { result.questions[index].title = question.title }
            if isBlank(result.questions[index].text) { result.questions[index].text = question.text }
        }
        for (index, example) in zip(examples.indices, original.examples) where isBlank(result.examples[index].text) {
            result.examples[index].text = example.text
        }
        return result
    }

    private static func major(_ id: String) -> String { String(id.prefix { $0 != "." }) }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

/// Programmes livrés avec Calliope, et corrections de l'enseignant. Les corrections sont dans un autre
/// dossier : une mise à jour ne les remplace jamais.
public struct ProgramStore: Sendable {
    public var official: URL?
    public var corrections: URL

    public init(official: URL? = ProgramStore.defaultOfficialDirectory(), corrections: URL) {
        self.official = official
        self.corrections = corrections
    }

    public func load(cycle: Int) -> SchoolProgram? {
        read(correctedFile(cycle)) ?? official(cycle: cycle)
    }

    public func official(cycle: Int) -> SchoolProgram? {
        official.flatMap { read($0.appendingPathComponent("cycle-\(cycle).md")) }
    }

    public func isCorrected(cycle: Int) -> Bool { read(correctedFile(cycle)) != nil }

    public func save(_ program: SchoolProgram, cycle: Int) throws {
        try FileManager.default.createDirectory(at: corrections, withIntermediateDirectories: true)
        try program.markdown.write(to: correctedFile(cycle), atomically: true, encoding: .utf8)
    }

    /// Revient au texte officiel.
    public func reset(cycle: Int) throws {
        let file = correctedFile(cycle)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    private func correctedFile(_ cycle: Int) -> URL { corrections.appendingPathComponent("cycle-\(cycle).md") }

    private func read(_ file: URL) -> SchoolProgram? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let program = SchoolProgram(markdown: text)
        return program.skills.isEmpty ? nil : program
    }

    /// Dans l'app (copié par `Scripts/make-app.sh`), sinon à la racine du dépôt.
    public static func defaultOfficialDirectory(sourceFile: String = #filePath) -> URL? {
        let root = URL(fileURLWithPath: sourceFile).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return [Bundle.main.resourceURL, root].compactMap { $0?.appendingPathComponent("Programmes", isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
