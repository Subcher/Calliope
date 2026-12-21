import Foundation
import Testing
@testable import AppLogic
@testable import LLMService

@Suite("Dictée fn et remplacement de sélection")
struct AppLogicTests {
    /// Envoie une suite d'événements ; renvoie les indices de ceux qui ont lancé ou arrêté la dictée.
    private func toggles(_ inputs: [TapToggleDetector.Input], maximumTap: TimeInterval = 0.8) -> [Int] {
        var detector = TapToggleDetector(maximumTap: maximumTap)
        return inputs.indices.filter { detector.handle(inputs[$0]) }
    }

    @Test func tapStartsThenTapStops() {
        let inputs: [TapToggleDetector.Input] = [
            .triggerDown(at: 10), .triggerDown(at: 10.1), // répétition automatique ignorée
            .triggerUp(at: 10.2),                         // 1er appui : lancer
            .otherKey,                                    // on tape du texte pendant la dictée
            .triggerDown(at: 20), .triggerUp(at: 20.1),   // 2e appui : arrêter
        ]
        #expect(toggles(inputs) == [2, 5])
    }

    @Test func longPressIgnored() {
        #expect(toggles([.triggerDown(at: 1), .triggerUp(at: 3)]).isEmpty)
    }

    @Test func fnUsedAsModifierIgnored() {
        let inputs: [TapToggleDetector.Input] = [
            .triggerUp(at: 0),                                 // relâchement sans appui
            .triggerDown(at: 1), .otherKey, .triggerUp(at: 1.2), // fn + flèche
            .triggerDown(at: 2), .triggerUp(at: 2.1),          // l'appui suivant compte
        ]
        #expect(toggles(inputs) == [5])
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
