import Foundation

/// Logique de la dictée « maintenir une touche pour parler » (touche fn / 🌐), sans AppKit.
///
/// - L'enregistrement démarre dès l'appui, pour ne pas perdre la première syllabe.
/// - Si une autre touche est pressée pendant l'appui, fn sert de modificateur
///   (fn + flèche, fn + F1…) : la dictée est annulée sans rien insérer.
/// - Un appui trop bref est un simple « tap » : annulé aussi.
public struct HoldToTalkDetector: Sendable, Equatable {
    public enum Input: Sendable, Equatable {
        /// Touche de dictée enfoncée (horodatage en secondes).
        case triggerDown(at: TimeInterval)
        /// Touche de dictée relâchée.
        case triggerUp(at: TimeInterval)
        /// N'importe quelle autre touche, ou un autre modificateur.
        case otherKey
    }

    public enum Action: Sendable, Equatable {
        /// Commencer à enregistrer.
        case start
        /// Arrêter et transcrire.
        case finish
        /// Arrêter et jeter l'enregistrement.
        case cancel
    }

    /// Durée minimale d'appui pour transcrire (en secondes).
    public var minimumHold: TimeInterval
    private var pressedAt: TimeInterval?
    private var spoiled = false

    public init(minimumHold: TimeInterval = 0.3) {
        self.minimumHold = minimumHold
    }

    public var isHolding: Bool { pressedAt != nil && !spoiled }

    public mutating func handle(_ input: Input) -> Action? {
        switch input {
        case let .triggerDown(time):
            guard pressedAt == nil else { return nil } // répétition automatique : ignorée
            pressedAt = time
            spoiled = false
            return .start
        case .otherKey:
            guard pressedAt != nil, !spoiled else { return nil }
            spoiled = true
            return .cancel
        case let .triggerUp(time):
            guard let start = pressedAt else { return nil }
            let wasSpoiled = spoiled
            pressedAt = nil
            spoiled = false
            if wasSpoiled { return nil } // déjà annulé
            return time - start >= minimumHold ? .finish : .cancel
        }
    }
}
