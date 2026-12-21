#if os(macOS)
import AppKit
import SwiftUI
import Observation
import AppLogic
import LLMService

/// Une action de l'assistant en cours ou terminée : réflexion, réponse en streaming, résultat.
@MainActor
@Observable
final class AssistantModel {
    enum Phase: Equatable {
        case idle
        /// Requête envoyée, rien reçu (chargement du modèle par Ollama).
        case waiting
        /// Le modèle réfléchit avant de répondre.
        case thinking
        /// La réponse arrive.
        case writing
        case done(truncated: Bool)
        case stopped
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var actionLabel = ""
    private(set) var answer = ""
    private(set) var thinkingCharacters = 0
    private(set) var startedAt: Date?
    /// Sélection au lancement, pour « Remplacer la sélection » (`nil` = action sur toute la séance).
    private(set) var selection: SelectionSnapshot?
    /// Message ponctuel (ex. remplacement impossible).
    var notice: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { phase == .waiting || phase == .thinking || phase == .writing }
    var hasAnswer: Bool { !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var trimmedAnswer: String { answer.trimmingCharacters(in: .whitespacesAndNewlines) }

    func run(
        action: LLMAction,
        label: String,
        document: String,
        selectedRange: NSRange,
        builder: PromptBuilder,
        provider: any LLMProvider,
        request makeRequest: (PreparedPrompt) -> LLMRequest
    ) {
        stop()
        notice = nil
        actionLabel = label
        answer = ""
        thinkingCharacters = 0
        selection = SelectionSnapshot(document: document, range: selectedRange)

        let source = selection?.text ?? document
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed("La séance est vide : écrivez ou dictez quelques notes d'abord.")
            return
        }
        let request: LLMRequest
        do {
            let prepared = try builder.build(action: action, selection: selection?.text, document: document)
            request = makeRequest(prepared)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }

        startedAt = Date()
        phase = .waiting
        task = Task { [weak self] in
            do {
                for try await event in provider.eventStream(for: request) {
                    guard let self, !Task.isCancelled else { return }
                    switch event {
                    case let .thinking(text):
                        self.thinkingCharacters += text.count
                        if self.phase == .waiting { self.phase = .thinking }
                    case let .text(text):
                        self.answer += text
                        if self.phase != .writing { self.phase = .writing }
                    case let .finished(truncated):
                        self.phase = .done(truncated: truncated)
                    }
                }
                if let self, self.isRunning, !Task.isCancelled {
                    self.phase = .done(truncated: false)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        if isRunning { phase = .stopped }
    }
}

/// Panneau de droite : actions en un clic et réponse du modèle.
struct AssistantPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let assistant = app.assistant
        VStack(alignment: .leading, spacing: 12) {
            header
            if let problem = app.ollamaProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions(disabled: assistant.isRunning || !app.editor.isAttached)
            Divider()
            status(assistant)
            ScrollView {
                Text(assistant.answer.isEmpty ? " " : assistant.trimmedAnswer)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)
            if let notice = assistant.notice {
                Text(notice).font(.callout).foregroundStyle(.orange)
            }
            resultButtons(assistant)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Assistant").font(.headline)
            Text("Modèle : \(app.llmModel)").font(.caption).foregroundStyle(.secondary)
            Text(app.editor.hasSelection ? "Porte sur : la sélection" : "Porte sur : la séance entière")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func actions(disabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(LLMAction.allCases) { action in
                Button {
                    app.runAssistant(action)
                } label: {
                    Text(app.label(for: action)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .controlSize(.large)
                .disabled(disabled)
            }
        }
    }

    @ViewBuilder
    private func status(_ assistant: AssistantModel) -> some View {
        switch assistant.phase {
        case .idle:
            Text("Choisissez une action. Elle porte sur la sélection, ou sur toute la séance s'il n'y en a pas.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .waiting, .thinking, .writing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(runningText(assistant, now: context.date)).font(.callout)
                }
                Spacer()
                Button("Arrêter") { assistant.stop() }
            }
        case let .done(truncated):
            VStack(alignment: .leading, spacing: 4) {
                Label("\(assistant.actionLabel) : terminé", systemImage: "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if truncated {
                    Text("⚠︎ Réponse coupée : la limite de longueur est atteinte (Réglages › Modèle).")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        case .stopped:
            Label("Arrêté", systemImage: "stop.circle").font(.callout).foregroundStyle(.secondary)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runningText(_ assistant: AssistantModel, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(assistant.startedAt ?? now))
        switch assistant.phase {
        case .waiting: return "\(assistant.actionLabel) : chargement du modèle… \(seconds) s"
        case .thinking: return "Le modèle réfléchit… \(seconds) s"
        default: return "Rédaction… \(seconds) s"
        }
    }

    @ViewBuilder
    private func resultButtons(_ assistant: AssistantModel) -> some View {
        if assistant.hasAnswer && !assistant.isRunning {
            VStack(alignment: .leading, spacing: 6) {
                Button("Insérer dans le document") {
                    app.editor.insertBlock(assistant.trimmedAnswer)
                    app.editor.focus()
                }
                .keyboardShortcut(.return, modifiers: .command)
                if let selection = assistant.selection {
                    Button("Remplacer la sélection") {
                        if let range = selection.currentRange(in: app.editor.text) {
                            app.editor.replace(range, with: assistant.trimmedAnswer)
                            app.editor.focus()
                        } else {
                            assistant.notice = "Le passage d'origine a été modifié entre-temps : utilisez « Insérer dans le document »."
                        }
                    }
                }
                Button("Copier") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(assistant.trimmedAnswer, forType: .string)
                }
            }
        }
    }
}
#endif
