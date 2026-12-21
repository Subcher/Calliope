import Foundation
import Testing
import CalliopeCore
@testable import AudioService
@testable import STTService

/// Génère un signal de test 16 kHz : bruit faible, puis « voix » (sinusoïde), puis bruit faible.
private func signal(silence1: Double, speech: Double, silence2: Double, sampleRate: Double = 16_000) -> [Float] {
    var generator = SystemRandomNumberGenerator()
    func noise(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * sampleRate)).map { _ in Float.random(in: -0.001...0.001, using: &generator) }
    }
    let speechSamples = (0..<Int(speech * sampleRate)).map { i in
        0.3 * Float(sin(2 * Double.pi * 220 * Double(i) / sampleRate))
    }
    return noise(silence1) + speechSamples + noise(silence2)
}

@Suite("Détection de silence (VAD)")
struct VADTests {
    @Test func levelOfSilenceAndTone() {
        #expect(EnergyVAD.levelDB([Float](repeating: 0, count: 480)) == -120)
        let tone = (0..<480).map { i in 0.5 * Float(sin(2 * Double.pi * 440 * Double(i) / 16_000)) }
        let level = EnergyVAD.levelDB(tone)
        #expect(level > -10 && level < -5) // ≈ -9 dBFS pour une sinusoïde d'amplitude 0,5
    }

    @Test func detectsStartAndEndOfSpeech() {
        var configuration = VADConfiguration()
        configuration.silenceDurationToStop = 0.8
        var vad = EnergyVAD(configuration: configuration)
        let samples = signal(silence1: 1.0, speech: 1.5, silence2: 1.5)

        // Envoi par paquets irréguliers, comme le ferait le micro.
        var events: [VADEvent] = []
        var index = 0
        let sizes = [1000, 4096, 333, 2048]
        var turn = 0
        while index < samples.count {
            let end = min(samples.count, index + sizes[turn % sizes.count])
            events += vad.process(Array(samples[index..<end]))
            index = end
            turn += 1
        }

        #expect(events.count == 2)
        guard events.count == 2,
              case let .speechStarted(start) = events[0],
              case let .speechEnded(end) = events[1]
        else { return }
        #expect(abs(start - 1.0) < 0.1)
        #expect(abs(end - (2.5 + 0.8)) < 0.15)
        #expect(!vad.isSpeaking)
    }

    @Test func shortClickIsNotSpeech() {
        var vad = EnergyVAD()
        let samples = signal(silence1: 0.5, speech: 0.05, silence2: 0.5)
        #expect(vad.process(samples).isEmpty)
        #expect(EnergyVAD.speechRange(in: samples) == nil)
    }

    @Test func speechRangeTrimsSilenceWithPadding() throws {
        let samples = signal(silence1: 2.0, speech: 1.0, silence2: 2.0)
        let range = try #require(EnergyVAD.speechRange(in: samples))
        let start = Double(range.lowerBound) / 16_000
        let end = Double(range.upperBound) / 16_000
        #expect(abs(start - (2.0 - 0.25)) < 0.06)
        #expect(abs(end - (3.0 + 0.35)) < 0.06)
    }

    @Test func pureSilenceHasNoSpeech() {
        #expect(EnergyVAD.speechRange(in: signal(silence1: 2, speech: 0, silence2: 0)) == nil)
        #expect(EnergyVAD.speechRange(in: []) == nil)
    }
}

@Suite("Dictée : prompt Whisper et nettoyage")
struct SpeechTextTests {
    @Test func vocabularyParsing() {
        let terms = WhisperPrompt.terms(from: "aquarelle, Gouache;\nmonotype\n\n# commentaire\naquarelle , Kandinsky")
        #expect(terms == ["aquarelle", "Gouache", "monotype", "Kandinsky"])
    }

    @Test func promptIsBoundedAndNaturalFrench() throws {
        let prompt = try #require(WhisperPrompt.build(vocabulary: "aquarelle, linogravure, Matisse"))
        #expect(prompt == "Séance d'arts plastiques. Vocabulaire : aquarelle, linogravure, Matisse.")

        let many = (1...500).map { "terme\($0)" }.joined(separator: ", ")
        let bounded = try #require(WhisperPrompt.build(vocabulary: many, maxCharacters: 120))
        #expect(bounded.count <= 120)
        #expect(bounded.hasSuffix("."))
        #expect(WhisperPrompt.build(vocabulary: " , \n") == nil)
    }

    @Test func defaultVocabularyFitsEntirely() {
        // Régression : l'ancien vocabulaire dépassait la limite et perdait ses 7 derniers noms.
        #expect(WhisperPrompt.omittedTerms(from: AppSettings.defaultWhisperVocabulary).isEmpty)
        #expect(WhisperPrompt.terms(from: AppSettings.defaultWhisperVocabulary).contains("Duchamp"))
        let many = (1...200).map { "terme\($0)" }.joined(separator: ", ")
        let omitted = WhisperPrompt.omittedTerms(from: many, maxCharacters: 120)
        #expect(omitted.first == "terme\(200 - omitted.count + 1)")
        #expect(omitted.last == "terme200")
    }

    @Test func removesKnownHallucinationsAndTags() {
        let raw = " Préparer la gouache [Musique] et les pinceaux (rires). Sous-titres réalisés par la communauté d'Amara.org "
        #expect(TranscriptCleaner.clean(raw) == "Préparer la gouache et les pinceaux.")
        #expect(TranscriptCleaner.clean("Merci d'avoir regardé cette vidéo !") == "")
        // Une parenthèse « normale » est conservée.
        #expect(TranscriptCleaner.clean("Kandinsky (1866-1944) peint.") == "Kandinsky (1866-1944) peint.")
    }

    @Test func insertionSpacing() {
        #expect(TranscriptCleaner.textForInsertion("bonjour", after: nil) == "bonjour")
        #expect(TranscriptCleaner.textForInsertion("bonjour", after: "a") == " bonjour")
        #expect(TranscriptCleaner.textForInsertion("bonjour", after: " ") == "bonjour")
        #expect(TranscriptCleaner.textForInsertion("bonjour", after: "\n") == "bonjour")
        #expect(TranscriptCleaner.textForInsertion("", after: "a") == "")
    }
}
