import Foundation

/// Place d'une séance dans sa séquence, donnée au modèle avec chaque demande.
public struct SeanceContext: Sendable, Equatable {
    public var cycle: Int
    public var notion: String
    /// Numéro de la séance (à partir de 1) et nombre de séances de la séquence.
    public var number: Int
    public var count: Int

    public init(cycle: Int, notion: String, number: Int, count: Int) {
        self.cycle = cycle
        self.notion = notion
        self.number = number
        self.count = count
    }

    public static func classes(ofCycle cycle: Int) -> String {
        cycle == 3 ? "CM1, CM2, 6e" : "5e, 4e, 3e"
    }

    public var promptText: String {
        let trimmed = notion.trimmingCharacters(in: .whitespacesAndNewlines)
        let theme = trimmed.isEmpty ? "" : " sur la notion « \(trimmed) »"
        return """
        Contexte : séance \(number) sur \(count) d'une séquence d'arts plastiques de cycle \(cycle) \
        (\(Self.classes(ofCycle: cycle)))\(theme). Une séance est un cours de 1 heure : les durées \
        indiquées doivent tenir dans ce temps, installation et rangement compris.
        """
    }
}
