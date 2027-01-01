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
    public static let planTemplateID = "plan-sequence"
    public static let seanceTemplateID = "structurer-seance"
    public static let researchTemplateID = "synthese-recherche"

    public var library: TemplateLibrary
    /// Limite de caractères pour le document complet passé en contexte (≈ 4 caractères par token).
    public var maxDocumentCharacters: Int

    /// Séquence de la séance en cours, ajoutée au prompt système. Ce n'est pas une variable de
    /// template : les fichiers déjà personnalisés par l'enseignant en profitent aussi.
    public var context: SeanceContext?

    /// Carnet de références de l'enseignant ; seules celles utiles à la demande sont envoyées.
    public var references: [ArtReference]

    /// Programme officiel du cycle ; seuls les éléments utiles à la demande sont envoyés.
    public var program: SchoolProgram?

    public init(
        library: TemplateLibrary, context: SeanceContext? = nil, references: [ArtReference] = [],
        program: SchoolProgram? = nil, maxDocumentCharacters: Int = 16_000
    ) {
        self.program = program
        self.library = library
        self.context = context
        self.references = references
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
    ///   - instruction: demande de l'enseignant pour cette fois (facultative).
    public func build(action: LLMAction, selection: String?, document: String, instruction: String = "") throws -> PreparedPrompt {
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
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instruction.isEmpty, variables["texte"]?.isEmpty == true {
            variables["texte"] = "(aucune note pour l'instant : pars de la demande de l'enseignant)"
        }
        var prompt = try build(templateID: action.templateID, variables: variables)
        // Pas une variable de template : les fichiers déjà personnalisés en profitent aussi.
        if !instruction.isEmpty {
            prompt.messages[1].content += """
            \n
            Demande de l'enseignant pour cette tâche. Elle passe avant toutes les autres consignes :

            <<<
            \(instruction)
            >>>
            """
        }
        if let program, action != .reformuler, action != .raccourcir {
            if let choice = context?.program, !choice.isEmpty {
                prompt.messages[0].content += "\n\n" + program.seanceText(choice)
            } else if action == .structurer {
                prompt.messages[0].content += "\n\n" + program.allSkillsText()
            }
        }
        // Reformuler ou raccourcir n'ajoute pas de référence, sauf si l'enseignant en demande une.
        let mentionedOnly = instruction.isEmpty && (action == .reformuler || action == .raccourcir)
        return completed(prompt, text: document + "\n" + instruction, mentionedOnly: mentionedOnly)
    }

    /// Plan d'une séquence, première étape de « Structurer les séances ».
    ///
    /// - Parameters:
    ///   - sequence: contexte d'une séance quelconque de la séquence (son numéro n'est pas utilisé).
    ///   - notes: séances qui contiennent déjà du texte, par numéro.
    ///   - questions: questionnements du programme parmi lesquels l'IA choisit.
    ///   - chosen: éléments du programme déjà choisis par l'enseignant, par numéro de séance.
    ///   - covered: éléments déjà travaillés dans les autres séquences du cycle (« C1.2 », « Q2.1 »).
    public func buildPlan(
        sequence: SeanceContext, notes: [(number: Int, title: String, text: String)],
        questions: [SchoolProgram.Question] = [], chosen: [Int: ProgramChoice] = [:], covered: Set<String> = []
    ) throws -> PreparedPrompt {
        var variables = [
            "cycle": String(sequence.cycle),
            "classes": SeanceContext.classes(ofCycle: sequence.cycle),
            "notion": sequence.notion,
            "nombre": String(sequence.count),
        ]
        if !sequence.theme.isEmpty { variables["theme"] = sequence.theme }
        if !sequence.details.isEmpty { variables["informations"] = sequence.details }
        if !notes.isEmpty {
            variables["notes"] = notes.map { "Séance \($0.number) : \($0.title)\n\($0.text.prefix(800))" }.joined(separator: "\n\n")
        }
        var builder = self
        builder.context = nil
        var prompt = try builder.build(templateID: Self.planTemplateID, variables: variables)
        if let program {
            prompt.messages[1].content += "\n\n" + program.planText(offered: questions, chosen: chosen, covered: covered, count: sequence.count)
        }
        let selected = ArtReferenceSelector.select(
            from: references, text: sequence.theme + "\n" + sequence.details, sequenceNotion: sequence.notion
        )
        if !selected.isEmpty { prompt.messages[0].content += "\n\n" + ArtReferenceSelector.promptText(selected) }
        return prompt
    }

    /// Une séance de la séquence, à partir du plan ; `context` donne son numéro.
    public func buildSeance(plan: String, text: String) throws -> PreparedPrompt {
        var variables = ["plan": plan, "numero": String(context?.number ?? 1)]
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { variables["texte"] = truncate(text) }
        var prompt = try build(templateID: Self.seanceTemplateID, variables: variables)
        if let program, let choice = context?.program, !choice.isEmpty {
            prompt.messages[0].content += "\n\n" + program.seanceText(choice)
        }
        return completed(prompt, text: plan + "\n" + text, mentionedOnly: false)
    }

    /// Prompt d'adaptation d'une séance maître à un groupe de niveau.
    public func buildAdaptation(master: String, groupName: String, groupDescription: String) throws -> PreparedPrompt {
        let prompt = try build(templateID: Self.adaptationTemplateID, variables: [
            "seance_maitre": master.trimmingCharacters(in: .whitespacesAndNewlines),
            "groupe_nom": groupName.trimmingCharacters(in: .whitespacesAndNewlines),
            "groupe_description": groupDescription.trimmingCharacters(in: .whitespacesAndNewlines),
        ])
        return completed(prompt, text: master, mentionedOnly: true)
    }

    /// Ajoute au prompt système les règles de mise en forme et les références utiles. Comme pour la
    /// séquence, les templates déjà personnalisés par l'enseignant en profitent aussi.
    private func completed(_ prompt: PreparedPrompt, text: String, mentionedOnly: Bool) -> PreparedPrompt {
        var prompt = prompt
        let selected = ArtReferenceSelector.select(
            from: references, text: text, sequenceNotion: context?.notion, mentionedOnly: mentionedOnly
        )
        if !selected.isEmpty { prompt.messages[0].content += "\n\n" + ArtReferenceSelector.promptText(selected) }
        prompt.messages[0].content += "\n\n" + Self.formattingRules
        return prompt
    }

    /// Les éléments du menu « / », que l'IA place d'elle-même dans ses textes.
    static let formattingRules = """
    Mise en forme : tes textes s'affichent dans un éditeur qui connaît les éléments ci-dessous. \
    Intègre-les naturellement, là où ils aident à lire ou à faire cours, sans tout encadrer. Les \
    consignes de l'enseignant passent avant ces conseils.
    - Consigne donnée aux élèves : `> [!important] Texte de la consigne`
    - Matériel : `> [!tip] Texte`
    - Point de vigilance ou sécurité : `> [!warning] Texte`
    - Aide, définition, astuce : `> [!note] Texte`
    - Suite d'un encadré : lignes suivantes commençant par `> `
    - Choses à préparer ou critères à cocher : `- [ ] élément`
    - Étapes dans l'ordre : `1. étape` ; énumération : `- élément`
    - Déroulé avec durées, comparaison : tableau Markdown, avec des cases courtes
    - Parole d'artiste ou texte cité : `> citation`
    - Séparation entre deux parties : `***`
    - Titres : `#`, `##` et `###` seulement
    Écris ces éléments directement, sans bloc de code, sans HTML ni LaTeX. Un extrait court reste \
    court : n'y ajoute un élément que s'il apporte quelque chose. Recopie sans les modifier les lignes \
    d'image `![…](…)`, n'en invente pas, et garde les balises `<span style="…">…</span>` déjà présentes \
    autour des passages correspondants.
    """

    func truncate(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxDocumentCharacters else { return trimmed }
        return String(trimmed.prefix(maxDocumentCharacters)) + "\n[…document tronqué…]"
    }
}
