import Foundation
import CalliopeCore

/// Ce que l'on sait d'une variante pour décider s'il faut la régénérer.
public struct VariantSnapshot: Sendable, Equatable {
    /// Texte actuel de la variante.
    public var content: String
    /// Empreinte du maître au moment de la dernière génération (`nil` = jamais générée).
    public var masterFingerprintAtGeneration: ContentFingerprint?
    /// Empreinte du texte tel que produit par le LLM (`nil` = jamais générée).
    public var generatedFingerprint: ContentFingerprint?

    public init(content: String, masterFingerprintAtGeneration: ContentFingerprint?, generatedFingerprint: ContentFingerprint?) {
        self.content = content
        self.masterFingerprintAtGeneration = masterFingerprintAtGeneration
        self.generatedFingerprint = generatedFingerprint
    }

    /// La variante a-t-elle été modifiée à la main depuis la génération ?
    public var isEditedByHand: Bool {
        guard let generatedFingerprint else {
            // Jamais générée : si elle contient du texte, c'est que l'enseignant l'a écrite.
            return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ContentFingerprint(content) != generatedFingerprint
    }
}

/// État d'une variante par rapport à sa séance maître.
public enum VariantStatus: Sendable, Equatable {
    /// Aucune variante pour ce groupe.
    case missing
    /// Générée à partir de la version actuelle du maître, non modifiée.
    case upToDate
    /// Générée à partir de la version actuelle du maître puis retouchée à la main.
    case editedByHand
    /// Le maître a changé depuis la génération ; la variante n'a pas été retouchée.
    case masterChanged
    /// Le maître a changé ET la variante a été retouchée : il faut demander avant de régénérer.
    case masterChangedAndEditedByHand
}

/// Décision quand l'utilisateur modifie le maître ou clique sur « Adapter ».
public enum RegenerationDecision: Sendable, Equatable {
    /// Rien à faire.
    case none
    /// On peut régénérer sans perte (la variante n'a pas été retouchée).
    case regenerate
    /// Régénérer écraserait des modifications manuelles : il faut demander confirmation.
    case askBeforeOverwriting
}

public enum VariantSync {
    public static func status(of variant: VariantSnapshot?, master: String) -> VariantStatus {
        guard let variant else { return .missing }
        if variant.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, variant.generatedFingerprint == nil {
            return .missing
        }
        let masterChanged: Bool
        if let fingerprint = variant.masterFingerprintAtGeneration {
            masterChanged = fingerprint != ContentFingerprint(master)
        } else {
            // Variante écrite entièrement à la main : on ne sait pas de quelle version elle dérive.
            masterChanged = false
        }
        switch (masterChanged, variant.isEditedByHand) {
        case (false, false): return .upToDate
        case (false, true): return .editedByHand
        case (true, false): return .masterChanged
        case (true, true): return .masterChangedAndEditedByHand
        }
    }

    /// Faut-il proposer une régénération après une modification du maître ?
    /// (Jamais d'écrasement silencieux d'une variante retouchée.)
    public static func decisionAfterMasterEdit(_ status: VariantStatus) -> RegenerationDecision {
        switch status {
        case .missing, .upToDate, .editedByHand: return .none
        case .masterChanged: return .regenerate
        case .masterChangedAndEditedByHand: return .askBeforeOverwriting
        }
    }

    /// Décision quand l'utilisateur demande explicitement d'adapter.
    public static func decisionForExplicitAdapt(_ status: VariantStatus) -> RegenerationDecision {
        switch status {
        case .missing, .upToDate, .masterChanged: return .regenerate
        case .editedByHand, .masterChangedAndEditedByHand: return .askBeforeOverwriting
        }
    }
}
