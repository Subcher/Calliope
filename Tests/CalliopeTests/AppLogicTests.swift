import Foundation
import Testing
@testable import AppLogic
@testable import LLMService

@Suite("Dictée fn et remplacement de sélection")
struct AppLogicTests {
    @Test func holdLongEnoughFinishes() {
        var detector = HoldToTalkDetector(minimumHold: 0.3)
        #expect(detector.handle(.triggerDown(at: 10)) == .start)
        #expect(detector.handle(.triggerDown(at: 10.1)) == nil, "répétition ignorée")
        #expect(detector.isHolding)
        #expect(detector.handle(.triggerUp(at: 12)) == .finish)
        #expect(!detector.isHolding)
    }

    @Test func shortTapCancels() {
        var detector = HoldToTalkDetector(minimumHold: 0.3)
        #expect(detector.handle(.triggerDown(at: 1)) == .start)
        #expect(detector.handle(.triggerUp(at: 1.1)) == .cancel)
    }

    @Test func fnUsedAsModifierCancelsOnce() {
        var detector = HoldToTalkDetector()
        #expect(detector.handle(.otherKey) == nil, "touche ordinaire sans fn : rien")
        #expect(detector.handle(.triggerDown(at: 0)) == .start)
        #expect(detector.handle(.otherKey) == .cancel)
        #expect(detector.handle(.otherKey) == nil)
        #expect(detector.handle(.triggerUp(at: 5)) == nil)
        // Un nouvel appui repart de zéro.
        #expect(detector.handle(.triggerDown(at: 6)) == .start)
        #expect(detector.handle(.triggerUp(at: 7)) == .finish)
    }

    @Test func selectionReplacedOnlyIfStillThere() throws {
        let document = "Intro. Étaler l'encre au rouleau. Fin."
        let range = (document as NSString).range(of: "Étaler l'encre au rouleau.")
        let snapshot = try #require(SelectionSnapshot(document: document, range: range))

        #expect(snapshot.currentRange(in: document) == range)
        // Texte ajouté avant : la sélection a bougé mais reste unique.
        let shifted = "Titre\n" + document
        #expect(snapshot.currentRange(in: shifted) == (shifted as NSString).range(of: snapshot.text))
        // Sélection retouchée : on ne remplace pas.
        #expect(snapshot.currentRange(in: "Intro. Étaler l'encre. Fin.") == nil)
        // Texte présent deux fois ailleurs : ambigu, on ne remplace pas.
        let twice = "X " + snapshot.text + " " + snapshot.text
        #expect(snapshot.currentRange(in: twice) == nil)
        // Sélection vide ou blanche : pas de remplacement possible.
        #expect(SelectionSnapshot(document: document, range: NSRange(location: 3, length: 0)) == nil)
        #expect(SelectionSnapshot(document: "a   b", range: NSRange(location: 1, length: 3)) == nil)
    }

    @Test func blockInsertionSeparatesParagraphs() {
        #expect(BlockInsertion.text(" Réponse ", before: nil, after: nil) == "Réponse\n")
        #expect(BlockInsertion.text("Réponse", before: "x", after: "y") == "\n\nRéponse\n\n")
        #expect(BlockInsertion.text("Réponse", before: "\n", after: "\n") == "Réponse")
        #expect(BlockInsertion.text("  ", before: "x", after: nil) == "")
    }

    @Test func genericEventStreamWrapsPlainProviders() async throws {
        let plain = FakeLLMProvider { _ in "Bonjour" }
        var events: [LLMEvent] = []
        for try await event in plain.eventStream(for: LLMRequest(model: "m", messages: [.user("U")])) {
            events.append(event)
        }
        #expect(events.last == .finished(stoppedAtTokenLimit: false))
        let text = events.compactMap { if case let .text(t) = $0 { t } else { nil } }.joined()
        #expect(text == "Bonjour")
    }

    @Test func ollamaEventStreamKeepsThinkingApart() async throws {
        let http = FakeHTTPClient { _ in
            .init(body: """
            {"message":{"content":"","thinking":"Je réfléchis."},"done":false}
            {"message":{"content":"Réponse"},"done":false}
            {"message":{"content":""},"done":true,"done_reason":"length"}
            """)
        }
        let provider: any LLMProvider = OllamaProvider(http: http)
        var events: [LLMEvent] = []
        for try await event in provider.eventStream(for: LLMRequest(model: "m", messages: [.user("U")])) {
            events.append(event)
        }
        #expect(events == [.thinking("Je réfléchis."), .text("Réponse"), .finished(stoppedAtTokenLimit: true)])
    }
}
