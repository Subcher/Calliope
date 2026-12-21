import Foundation

/// Logique de la dictée « un appui pour lancer, un appui pour arrêter » (touche fn / 🌐), sans AppKit.
///
/// Un appui compte quand la touche est relâchée, et seulement si :
/// - aucune autre touche ni aucun autre modificateur n'a été pressé entre-temps
///   (fn + flèche, fn + F1… restent des raccourcis normaux) ;
/// - l'appui est bref (une touche gardée enfoncée longtemps est ignorée).
public struct TapToggleDetector: Sendable, Equatable {
    public enum Input: Sendable, Equatable {
        /// Touche de dictée enfoncée (horodatage en secondes).
        case triggerDown(at: TimeInterval)
        /// Touche de dictée relâchée.
        case triggerUp(at: TimeInterval)
        /// N'importe quelle autre touche, ou un autre modificateur.
        case otherKey
    }

    /// Durée maximale d'un appui (en secondes).
    public var maximumTap: TimeInterval
    private var pressedAt: TimeInterval?
    private var spoiled = false

    public init(maximumTap: TimeInterval = 0.8) {
        self.maximumTap = maximumTap
    }

    /// Renvoie `true` quand l'appui doit lancer ou arrêter la dictée.
    public mutating func handle(_ input: Input) -> Bool {
        switch input {
        case let .triggerDown(time):
            guard pressedAt == nil else { return false } // répétition automatique : ignorée
            pressedAt = time
            spoiled = false
            return false
        case .otherKey:
            if pressedAt != nil { spoiled = true }
            return false
        case let .triggerUp(time):
            guard let start = pressedAt else { return false }
            pressedAt = nil
            return !spoiled && time - start <= maximumTap
        }
    }
}
