import Foundation

/// Les neuf notions du programme d'arts plastiques du collège.
public enum ArtNotion: String, CaseIterable, Sendable, Identifiable {
    case forme, espace, lumiere, couleur, matiere, geste, support, outil, temps

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .forme: "Forme"
        case .espace: "Espace"
        case .lumiere: "Lumière"
        case .couleur: "Couleur"
        case .matiere: "Matière"
        case .geste: "Geste"
        case .support: "Support"
        case .outil: "Outil"
        case .temps: "Temps"
        }
    }

    /// Le programme de cycle 3 parle de « corps » là où celui de cycle 4 parle de « geste ».
    public func title(forCycle cycle: Int) -> String {
        self == .geste && cycle == 3 ? "Corps" : title
    }

    /// La notion est-elle nommée dans ce texte ? (« la couleur », « Lumières »…)
    func isNamed(inWords words: Set<String>) -> Bool {
        let names = self == .geste ? ["geste", "corps"] : [rawValue]
        return names.contains { words.contains($0) || words.contains($0 + "s") }
    }
}

/// Une référence artistique du carnet de l'enseignant.
public struct ArtReference: Sendable, Equatable {
    public var notion: ArtNotion
    public var artist: String
    public var title: String
    public var date: String
    public var notes: String

    public init(notion: ArtNotion, artist: String, title: String, date: String = "", notes: String = "") {
        self.notion = notion
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.date = date.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var promptLine: String {
        var line = "- [\(notion.title)] " + [artist, title.isEmpty ? "" : "*\(title)*", date].filter { !$0.isEmpty }.joined(separator: ", ")
        if !notes.isEmpty { line += " : " + notes.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return line
    }
}

/// Choisit dans le carnet ce qui est utile à une demande. Tout envoyer à chaque fois ralentirait
/// un modèle local et prendrait la place de la réponse.
public enum ArtReferenceSelector {
    /// - Parameter mentionedOnly: seulement les œuvres et artistes déjà cités dans le texte
    ///   (adapter, reformuler : l'IA ne doit pas ajouter de référence).
    public static func select(
        from references: [ArtReference], text: String, sequenceNotion: String?,
        mentionedOnly: Bool = false, maxCharacters: Int = 3000
    ) -> [ArtReference] {
        let folded = fold(text)
        let textWords = words(folded)
        let notionWords = words(fold(sequenceNotion ?? ""))
        func score(_ reference: ArtReference) -> Int {
            if isMentioned(reference, in: folded, words: textWords) { return 3 }
            if mentionedOnly { return 0 }
            if reference.notion.isNamed(inWords: notionWords) { return 2 }
            return reference.notion.isNamed(inWords: textWords) ? 1 : 0
        }
        let scored = references
            .filter { !$0.artist.isEmpty || !$0.title.isEmpty }
            .map { (reference: $0, score: score($0)) }
        var candidates = scored.filter { $0.score > 0 }
        // Aucun lien trouvé : le modèle choisira lui-même dans le carnet.
        if candidates.isEmpty, !mentionedOnly { candidates = scored }
        var remaining = maxCharacters
        var selected: [ArtReference] = []
        for (_, candidate) in candidates.enumerated().sorted(by: { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }) {
            let length = candidate.reference.promptLine.count
            guard length <= remaining else { continue }
            remaining -= length
            selected.append(candidate.reference)
        }
        return selected
    }

    private static func isMentioned(_ reference: ArtReference, in text: String, words: Set<String>) -> Bool {
        let title = fold(reference.title)
        if title.count >= 5, text.contains(title) { return true }
        let artist = fold(reference.artist)
        if artist.count >= 4, text.contains(artist) { return true }
        // Le nom de famille seul (« Soulages »).
        guard let name = artist.split(whereSeparator: { !$0.isLetter }).last, name.count >= 4 else { return false }
        return words.contains(String(name))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    private static func words(_ folded: String) -> Set<String> {
        Set(folded.split { !$0.isLetter }.map(String.init))
    }

    static func promptText(_ references: [ArtReference]) -> String {
        """
        Carnet de références artistiques de l'enseignant :
        \(references.map(\.promptLine).joined(separator: "\n"))

        Consulte ce carnet quand une référence artistique est utile à la demande. Choisis d'abord dans \
        ce carnet, seulement ce qui sert vraiment le propos, et explique le lien avec la séance. Les \
        informations du carnet sont sûres : pas besoin de « (à vérifier) ». N'en ajoute aucune quand on \
        te demande seulement de reformuler, de raccourcir ou d'adapter.
        """
    }
}
