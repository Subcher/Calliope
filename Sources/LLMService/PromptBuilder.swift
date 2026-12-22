import Foundation

/// Actions IA proposées en un clic dans l'éditeur.
public enum LLMAction: String, CaseIterable, Sendable, Identifiable {
    case structurer
    case reformuler
    case developper
    case raccourcir
    case exercices

    public var id: String { rawValue }

    /// Identifiant du template correspondant (nom du fichier dans le dossier des templates).
    public var templateID: String { rawValue }

    /// Libellé par défaut (le titre du template, s'il existe, est prioritaire dans l'interface).
    public var defaultLabel: String {
        switch self {
        case .structurer: return "Structurer en séance"
        case .reformuler: return "Reformuler"
        case .developper: return "Développer"
        case .raccourcir: return "Raccourcir"
        case .exercices: return "Proposer des exercices / situations de recherche"
        }
    }
}

/// Prompt prêt à être envoyé au modèle.
public struct PreparedPrompt: Sendable, Equatable {
    public var messages: [LLMMessage]
    public var temperature: Double?

    public func request(model: String, contextLength: Int?, maxOutputTokens: Int? = nil, thinking: Bool? = nil) -> LLMRequest {
        LLMRequest(model: model, messages: messages, temperature: temperature, contextLength: contextLength,
                   maxOutputTokens: maxOutputTokens, thinking: thinking)
    }
}

/// Construit les messages envoyés au LLM à partir des templates modifiables.
///
/// Le prompt système vient toujours du fichier `systeme.md` ; le message utilisateur vient du
/// template de l'action. Les variables disponibles sont documentées dans `Templates/LISEZMOI.txt`.
public struct PromptBuilder: Sendable {
    public static let systemTemplateID = "systeme"
    public static let adaptationTemplateID = "adapter-niveau"
    public static let researchTemplateID = "synthese-recherche"

    public var library: TemplateLibrary
    /// Limite de caractères pour le document complet passé en contexte (≈ 4 caractères par token).
    public var maxDocumentCharacters: Int

    /// Séquence de la séance en cours, ajoutée au prompt système. Ce n'est pas une variable de
    /// template : les fichiers déjà personnalisés par l'enseignant en profitent aussi.
    public var context: SeanceContext?

    public init(library: TemplateLibrary, context: SeanceContext? = nil, maxDocumentCharacters: Int = 16_000) {
        self.library = library
        self.context = context
        self.maxDocumentCharacters = maxDocumentCharacters
    }

    /// Prompt générique : système + template `templateID` rempli avec `variables`.
    public func build(templateID: String, variables: [String: String]) throws -> PreparedPrompt {
        var system = try library.template(Self.systemTemplateID).render(variables)
        if let context { system += "\n\n" + context.promptText }
        let template = try library.template(templateID)
        let user = try template.render(variables)
        return PreparedPrompt(messages: [.system(system), .user(user)], temperature: template.temperature)
    }

    /// Prompt pour une action de l'éditeur.
    ///
    /// - Parameters:
    ///   - selection: texte sélectionné (vide ou `nil` = l'action porte sur tout le document).
    ///   - document: document complet.
    public func build(action: LLMAction, selection: String?, document: String) throws -> PreparedPrompt {
        let trimmedSelection = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasSelection = !trimmedSelection.isEmpty
        var variables: [String: String] = [
            "texte": hasSelection ? trimmedSelection : document.trimmingCharacters(in: .whitespacesAndNewlines),
            "portee": hasSelection ? "un extrait de la séance" : "la séance complète",
        ]
        // Le document complet n'est utile en contexte que si l'on travaille sur une sélection.
        if hasSelection {
            variables["document"] = truncate(document)
        }
        return try build(templateID: action.templateID, variables: variables)
    }

    /// Prompt d'adaptation d'une séance maître à un groupe de niveau.
    public func buildAdaptation(master: String, groupName: String, groupDescription: String) throws -> PreparedPrompt {
        var prompt = try build(templateID: Self.adaptationTemplateID, variables: [
            "seance_maitre": master.trimmingCharacters(in: .whitespacesAndNewlines),
            "groupe_nom": groupName.trimmingCharacters(in: .whitespacesAndNewlines),
            "groupe_description": groupDescription.trimmingCharacters(in: .whitespacesAndNewlines),
        ])
        // Mise en forme propre à Calliope, à ne pas perdre en route.
        prompt.messages[0].content += "\n\n" + Self.formattingRules
        return prompt
    }

    static let formattingRules = """
    Mise en forme : recopie sans les modifier les lignes d'image `![…](…)`. Tu peux garder et utiliser \
    les encadrés (`> [!note]`, `> [!important]`, `> [!warning]`, `> [!tip]`), les cases à cocher \
    (`- [ ]`) et les tableaux Markdown. Garde les balises `<span style="…">…</span>` autour des \
    passages correspondants.
    """

    func truncate(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxDocumentCharacters else { return trimmed }
        return String(trimmed.prefix(maxDocumentCharacters)) + "\n[…document tronqué…]"
    }
}
