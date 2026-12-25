import Foundation

/// Une remarque de bulletin écrite par l'enseignant, dont l'IA peut s'inspirer.
public struct ReportRemark: Sendable, Equatable {
    public var category: String
    public var text: String

    public init(category: String, text: String) {
        self.category = category
        self.text = text
    }

    /// Une remarque par ligne ; les puces d'une liste collée sont retirées.
    public static func parse(_ lines: String, category: String) -> [ReportRemark] {
        lines.split(whereSeparator: \.isNewline).compactMap { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            for bullet in ["- ", "• ", "* ", "– "] where text.hasPrefix(bullet) {
                text = String(text.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
            }
            return text.isEmpty ? nil : ReportRemark(category: category.trimmingCharacters(in: .whitespaces), text: text)
        }
    }
}

/// Reformulation d'une appréciation de bulletin.
public enum ReportRemarks {
    public static let templateID = "reformuler-remarque"

    /// Le prompt système des séances ne convient pas ici : tout est dans le template.
    public static func prompt(
        library: TemplateLibrary, text: String, instruction: String, remarks: [ReportRemark]
    ) throws -> PreparedPrompt {
        let template = try library.template(templateID)
        var variables = ["texte": text.trimmingCharacters(in: .whitespacesAndNewlines)]
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty { variables["consigne"] = instruction }
        let selected = select(from: remarks, for: text + " " + instruction)
        if !selected.isEmpty {
            variables["remarques"] = selected.map { "- [\($0.category)] \($0.text)" }.joined(separator: "\n")
        }
        return PreparedPrompt(messages: [.user(try template.render(variables))], temperature: template.temperature)
    }

    /// Synthèse de plusieurs remarques : celles d'une classe, ou celles d'un élève dans chaque matière.
    public enum Summary: Sendable {
        case classe, eleve

        public var templateID: String { self == .classe ? "appreciation-classe" : "appreciation-eleve" }
    }

    /// Les modèles viennent de la liste de l'enseignant : les catégories dont le nom contient
    /// « classe » pour une classe, les autres pour un élève.
    public static func summaryPrompt(
        _ summary: Summary, library: TemplateLibrary, lines: [String], instruction: String,
        remarks: [ReportRemark], maxCharacters: Int = 14_000
    ) throws -> PreparedPrompt {
        let template = try library.template(summary.templateID)
        // Au-delà de la limite, on raccourcit chaque remarque plutôt que d'en oublier.
        let total = lines.reduce(0) { $0 + $1.count }
        let share = total > maxCharacters ? maxCharacters / max(lines.count, 1) : Int.max
        var variables = [
            "nombre": String(lines.count),
            "remarques": lines.map { "- " + $0.prefix(share) }.joined(separator: "\n"),
        ]
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty { variables["consigne"] = instruction }
        func isAboutClass(_ remark: ReportRemark) -> Bool { remark.category.localizedCaseInsensitiveContains("classe") }
        let examples = summary == .classe
            ? Array(remarks.filter(isAboutClass).prefix(12))
            : select(from: remarks.filter { !isAboutClass($0) }, for: lines.joined(separator: " ") + " " + instruction, maxCount: 12)
        if !examples.isEmpty { variables["exemples"] = examples.map { "- " + $0.text }.joined(separator: "\n") }
        return PreparedPrompt(messages: [.user(try template.render(variables))], temperature: template.temperature)
    }

    /// Les remarques qui parlent de la même chose d'abord, puis quelques-unes de chaque catégorie
    /// pour le ton. Une longue liste entière ralentirait un modèle local.
    static func select(from remarks: [ReportRemark], for query: String, maxCount: Int = 20, maxCharacters: Int = 2500) -> [ReportRemark] {
        let wanted = stems(query)
        let scored = remarks.enumerated().map { index, remark in
            (index: index, remark: remark, score: wanted.intersection(stems(remark.category + " " + remark.text)).count)
        }
        let close = scored.filter { $0.score > 0 }.sorted { ($1.score, $0.index) < ($0.score, $1.index) }.map(\.remark)

        var seen: [String: Int] = [:]
        let others = scored.filter { $0.score == 0 }.map { item in
            let rank = seen[item.remark.category, default: 0]
            seen[item.remark.category] = rank + 1
            return (rank: rank, index: item.index, remark: item.remark)
        }.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }.map(\.remark)

        var remaining = maxCharacters
        var selected: [ReportRemark] = []
        for remark in close + others where selected.count < maxCount && remark.text.count <= remaining {
            remaining -= remark.text.count
            selected.append(remark)
        }
        return selected
    }

    /// Débuts de mots, sans accents : « bavarde » et « bavardages » se ressemblent.
    private static func stems(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        return Set(folded.split { !$0.isLetter }.map(String.init)
            .filter { $0.count >= 4 && !commonWords.contains($0) }
            .map { String($0.prefix(5)) })
    }

    private static let commonWords: Set<String> = [
        "dans", "avec", "pour", "mais", "plus", "tres", "bien", "cette", "sont", "etre", "avoir", "fait", "faire",
        "trop", "tout", "tous", "toute", "toutes", "leur", "elle", "nous", "vous", "votre", "encore", "aussi", "sans",
        "eleve", "trimestre", "semestre", "annee", "classe", "arts", "plastiques", "doit", "peut", "faut",
    ]

    /// Texte prêt pour un champ de Pronote : ni gras, ni guillemets autour, ni retour à la ligne en trop.
    public static func clean(_ output: String, original: String) -> String {
        var text = AIMarkdown.normalize(output).replacingOccurrences(of: "**", with: "")
        if !original.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) {
            text = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        }
        for (open, close) in [("«", "»"), ("“", "”"), ("\"", "\"")] where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) {
            let inner = String(text.dropFirst().dropLast())
            if !inner.contains(open), !inner.contains(close) { text = inner.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return text
    }
}
