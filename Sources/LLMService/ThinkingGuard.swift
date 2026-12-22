import Foundation

extension LLMProvider {
    /// Comme `eventStream`, mais une réflexion trop longue ne peut plus empêcher la réponse.
    ///
    /// La réflexion compte dans `maxOutputTokens` : un modèle qui réfléchit trop atteint la limite
    /// sans avoir rien écrit. On l'interrompt à la moitié de la limite, et on redemande la réponse
    /// sans réflexion. Même chose si la génération se termine sans aucun texte.
    public func guardedEventStream(for request: LLMRequest) -> AsyncThrowingStream<LLMEvent, Error> {
        guard request.thinking != false else { return eventStream(for: request) }
        // Environ 4 caractères par token.
        let budget = request.maxOutputTokens.map { $0 / 2 * 4 } ?? .max
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if try await !forward(request, thinkingBudget: budget, to: continuation) {
                        try Task.checkCancellation()
                        var direct = request
                        direct.thinking = false
                        for try await event in eventStream(for: direct) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Transmet les événements ; `false` si le modèle a réfléchi sans rien écrire.
    /// Quitter la boucle abandonne le flux, ce qui arrête la génération.
    private func forward(
        _ request: LLMRequest, thinkingBudget: Int,
        to continuation: AsyncThrowingStream<LLMEvent, Error>.Continuation
    ) async throws -> Bool {
        var thinking = 0
        var hasText = false
        for try await event in eventStream(for: request) {
            switch event {
            case let .thinking(text):
                thinking += text.count
                if !hasText, thinking > thinkingBudget { return false }
            case let .text(text):
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasText = true }
            case .finished:
                if !hasText, thinking > 0 { return false }
            }
            continuation.yield(event)
        }
        return hasText || thinking == 0
    }
}
