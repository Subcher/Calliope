import Foundation

/// Place d'une séance dans sa séquence, donnée au modèle avec chaque demande.
public struct SeanceContext: Sendable, Equatable {
    public var cycle: Int
    public var notion: String
    /// Numéro de la séance (à partir de 1) et nombre de séances de la séquence.
    public var number: Int
    public var count: Int
    /// Thème et informations écrits par l'enseignant dans la séquence.
    public var theme: String
    public var details: String
    /// Compétences et questionnements du programme choisis pour cette séance.
    public var program: ProgramChoice

    public init(cycle: Int, notion: String, number: Int, count: Int, theme: String = "", details: String = "", program: ProgramChoice = ProgramChoice()) {
        self.program = program
        self.cycle = cycle
        self.notion = notion
        self.number = number
        self.count = count
        self.theme = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        self.details = String(details.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
    }

    public static func classes(ofCycle cycle: Int) -> String {
        cycle == 3 ? "CM1, CM2, 6e" : "5e, 4e, 3e"
    }

    public var promptText: String {
        let trimmed = notion.trimmingCharacters(in: .whitespacesAndNewlines)
        let notionText = trimmed.isEmpty ? "" : " sur la notion « \(trimmed) »"
        let text = """
        Contexte : séance \(number) sur \(count) d'une séquence d'arts plastiques de cycle \(cycle) \
        (\(Self.classes(ofCycle: cycle)))\(notionText). Une séance est un cours de 1 heure : les durées \
        indiquées doivent tenir dans ce temps, installation et rangement compris.
        """
        return text
            + (theme.isEmpty ? "" : "\nThème de la séquence : \(theme)")
            + (details.isEmpty ? "" : "\nInformations de l'enseignant sur la séquence :\n\(details)")
    }
}
