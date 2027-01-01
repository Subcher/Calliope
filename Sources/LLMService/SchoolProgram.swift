import Foundation

/// Programme officiel d'un cycle, lu dans `Programmes/cycle-N.md`.
///
/// Le texte officiel est gardé mot pour mot. Chaque élément a un numéro (« 1.2 ») : l'IA ne renvoie
/// que ces numéros, et Calliope recopie elle-même le texte. Elle ne peut donc pas en inventer.
public struct SchoolProgram: Sendable, Equatable {
    public struct Skill: Sendable, Equatable, Identifiable {
        public var id: String
        public var domain: String
        public var text: String
    }

    public struct Question: Sendable, Equatable, Identifiable {
        public var id: String
        public var theme: String
        public var title: String
        public var text: String
        public var notions: [ArtNotion]
    }

    public struct Example: Sendable, Equatable {
        public var text: String
        public var questions: [String]
    }

    public var title = ""
    public var introduction = ""
    public var skills: [Skill] = []
    public var questions: [Question] = []
    public var examples: [Example] = []

    public init(markdown: String) {
        enum Section { case none, introduction, skills, questions, examples }
        var section = Section.none
        var heading = "", major = 0, minor = 0, isComment = false
        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("<!--") { isComment = true }
            if isComment {
                if line.hasSuffix("-->") { isComment = false }
                continue
            }
            if line.hasPrefix("#### ") {
                section = .examples
            } else if line.hasPrefix("### ") {
                heading = String(line.dropFirst(4))
                major += 1
                minor = 0
                if section == .examples { section = .questions }
            } else if line.hasPrefix("## ") {
                let name = line.dropFirst(3).lowercased()
                section = name.hasPrefix("comp") ? .skills : name.hasPrefix("question") ? .questions : .introduction
                major = 0
            } else if line.hasPrefix("# ") {
                title = String(line.dropFirst(2))
            } else if section == .introduction {
                introduction += raw + "\n"
            } else if line.hasPrefix("- ") {
                let (text, marks) = Self.splitMarks(String(line.dropFirst(2)))
                minor += 1
                switch section {
                case .skills:
                    skills.append(Skill(id: "\(major).\(minor)", domain: heading, text: text))
                case .questions:
                    let parts = text.components(separatedBy: "** : ")
                    let name = parts.count > 1 ? parts[0].replacingOccurrences(of: "**", with: "") : text
                    questions.append(Question(
                        id: "\(major).\(minor)", theme: heading, title: name,
                        text: parts.dropFirst().joined(separator: "** : "), notions: marks.compactMap(ArtNotion.init(rawValue:))
                    ))
                case .examples:
                    examples.append(Example(text: text, questions: marks))
                default:
                    break
                }
            }
        }
        introduction = introduction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// « texte {a, b} » → (« texte », [« a », « b »])
    private static func splitMarks(_ line: String) -> (String, [String]) {
        guard line.hasSuffix("}"), let open = line.lastIndex(of: "{") else { return (line, []) }
        let marks = line[line.index(after: open)...].dropLast().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return (line[..<open].trimmingCharacters(in: .whitespaces), marks)
    }

    /// Questionnements liés à une notion (tous si elle est inconnue), ceux qui parlent du thème en premier.
    public func questions(for notion: ArtNotion?, theme: String) -> [Question] {
        let words = Self.words(theme)
        return questions.enumerated()
            .filter { notion.map($0.element.notions.contains) ?? true }
            .map { (offset: $0.offset, question: $0.element, score: words.intersection(Self.words($0.element.title + " " + $0.element.text)).count) }
            .sorted { ($1.score, $0.offset) < ($0.score, $1.offset) }
            .map(\.question)
    }

    /// Mots d'au moins cinq lettres, sans accents ni pluriel.
    private static func words(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        return Set(folded.split { !$0.isLetter }.filter { $0.count >= 5 }.map { $0.hasSuffix("s") ? String($0.dropLast()) : String($0) })
    }
}
