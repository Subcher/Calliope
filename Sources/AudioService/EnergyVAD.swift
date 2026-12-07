import Foundation

/// Réglages de la détection d'activité vocale.
public struct VADConfiguration: Sendable, Equatable {
    /// Fréquence d'échantillonnage attendue (Whisper travaille en 16 kHz mono).
    public var sampleRate: Double = 16_000
    /// Durée d'une trame d'analyse.
    public var frameDuration: Double = 0.03
    /// Écart (en dB) au-dessus du bruit de fond pour considérer qu'il y a de la voix.
    public var thresholdAboveNoiseDB: Float = 12
    /// Niveau absolu minimal (dBFS) pour considérer qu'il y a de la voix.
    public var absoluteMinimumDB: Float = -50
    /// Durée minimale de voix continue pour déclarer le début de parole (évite les clics).
    public var minimumSpeechDuration: Double = 0.15
    /// Durée de silence après la parole pour déclarer la fin.
    public var silenceDurationToStop: Double = 1.5
    /// Marge conservée avant / après la parole lors du découpage.
    public var paddingBefore: Double = 0.25
    public var paddingAfter: Double = 0.35

    public init() {}

    public init(silenceDurationToStop: Double) {
        self.silenceDurationToStop = silenceDurationToStop
    }

    var frameLength: Int { max(1, Int(sampleRate * frameDuration)) }
}

public enum VADEvent: Sendable, Equatable {
    /// La parole commence (temps en secondes depuis le début du flux).
    case speechStarted(at: Double)
    /// Silence prolongé après de la parole.
    case speechEnded(at: Double)
}

/// Détection d'activité vocale fondée sur l'énergie, avec bruit de fond adaptatif.
///
/// Simple, sans modèle, suffisant pour : arrêter automatiquement une dictée après un silence,
/// et retirer les silences de début/fin avant d'envoyer l'audio à Whisper (qui a tendance à
/// « halluciner » des phrases sur du silence).
public struct EnergyVAD: Sendable {
    public let configuration: VADConfiguration
    public private(set) var isSpeaking = false
    public private(set) var noiseFloorDB: Float = -60

    private var pending: [Float] = []
    private var processedFrames = 0
    private var speechRunFrames = 0
    private var silenceRunFrames = 0

    public init(configuration: VADConfiguration = VADConfiguration()) {
        self.configuration = configuration
    }

    /// Niveau RMS d'une trame en dBFS.
    public static func levelDB<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        guard !samples.isEmpty else { return -120 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        let rms = (sum / Float(samples.count)).squareRoot()
        return rms > 0 ? max(-120, 20 * log10(rms)) : -120
    }

    func isVoice(_ level: Float) -> Bool {
        level >= configuration.absoluteMinimumDB && level >= noiseFloorDB + configuration.thresholdAboveNoiseDB
    }

    /// Analyse de nouveaux échantillons (16 kHz mono) et renvoie les événements détectés.
    public mutating func process(_ samples: [Float]) -> [VADEvent] {
        pending.append(contentsOf: samples)
        let frameLength = configuration.frameLength
        let startFrames = max(1, Int((configuration.minimumSpeechDuration / configuration.frameDuration).rounded()))
        let stopFrames = max(1, Int((configuration.silenceDurationToStop / configuration.frameDuration).rounded()))
        var events: [VADEvent] = []
        var offset = 0

        while pending.count - offset >= frameLength {
            let frame = pending[offset..<(offset + frameLength)]
            offset += frameLength
            processedFrames += 1
            let level = Self.levelDB(frame)
            let time = Double(processedFrames) * configuration.frameDuration

            if isVoice(level) {
                speechRunFrames += 1
                silenceRunFrames = 0
                if !isSpeaking, speechRunFrames >= startFrames {
                    isSpeaking = true
                    events.append(.speechStarted(at: time - Double(speechRunFrames) * configuration.frameDuration))
                }
            } else {
                speechRunFrames = 0
                // Le bruit de fond n'est mis à jour que hors parole.
                if !isSpeaking {
                    noiseFloorDB = 0.95 * noiseFloorDB + 0.05 * level
                }
                if isSpeaking {
                    silenceRunFrames += 1
                    if silenceRunFrames >= stopFrames {
                        isSpeaking = false
                        silenceRunFrames = 0
                        events.append(.speechEnded(at: time))
                    }
                }
            }
        }
        pending.removeFirst(offset)
        return events
    }

    /// Plage utile d'un enregistrement complet : de la première à la dernière trame de voix,
    /// avec une petite marge. Renvoie `nil` s'il n'y a pas de parole (inutile d'appeler Whisper).
    public static func speechRange(in samples: [Float], configuration: VADConfiguration = VADConfiguration()) -> Range<Int>? {
        let frameLength = configuration.frameLength
        guard samples.count >= frameLength else { return nil }

        // Bruit de fond estimé sur les trames les plus calmes (20e percentile).
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / frameLength)
        var start = 0
        while start + frameLength <= samples.count {
            levels.append(levelDB(samples[start..<(start + frameLength)]))
            start += frameLength
        }
        let sorted = levels.sorted()
        let noiseFloor = sorted[min(sorted.count - 1, sorted.count / 5)]
        let threshold = max(configuration.absoluteMinimumDB, noiseFloor + configuration.thresholdAboveNoiseDB)
        let minimumRun = max(1, Int((configuration.minimumSpeechDuration / configuration.frameDuration).rounded()))

        // Première et dernière séquence de voix suffisamment longue.
        var first: Int?
        var last: Int?
        var run = 0
        for (index, level) in levels.enumerated() {
            if level >= threshold {
                run += 1
                if run >= minimumRun {
                    if first == nil { first = index - run + 1 }
                    last = index
                }
            } else {
                run = 0
            }
        }
        guard let first, let last else { return nil }
        let before = Int(configuration.paddingBefore * configuration.sampleRate)
        let after = Int(configuration.paddingAfter * configuration.sampleRate)
        let lower = max(0, first * frameLength - before)
        let upper = min(samples.count, (last + 1) * frameLength + after)
        return lower..<upper
    }
}
