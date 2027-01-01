#if os(macOS)
import SwiftUI
import SwiftData
import Observation
import LLMService
import Persistence

/// « Structurer les séances » : un plan de la séquence, puis chaque séance l'une après l'autre.
///
/// Tout est copié au lancement : modifier ou supprimer une séance pendant ce temps est sans danger.
@MainActor
@Observable
final class StructuringModel {
    struct Job {
        let seanceID: UUID
        /// Complété par les éléments du programme choisis dans le plan.
        var context: SeanceContext
        /// Texte au lancement : les notes de l'enseignant, et de quoi repérer une modification.
        let text: String
    }

    enum Step: Equatable { case plan, seance(Int) }

    private(set) var sequenceID: UUID?
    private(set) var isRunning = false
    private(set) var step: Step = .plan
    private(set) var isThinking = false
    private(set) var startedAt: Date?
    private(set) var finishedCount = 0
    private(set) var jobs: [Job] = []
    private(set) var problems: [String] = []

    @ObservationIgnored private var task: Task<Void, Never>?

    func isWriting(_ seance: UUID) -> Bool {
        guard isRunning, case let .seance(index) = step else { return false }
        return jobs[index].seanceID == seance
    }

    func start(
        sequenceID: UUID, jobs: [Job], plan: PreparedPrompt,
        program: SchoolProgram?, offeredQuestions: [String],
        prompt: @escaping (_ job: Job, _ plan: String) throws -> PreparedPrompt,
        provider: any LLMProvider,
        request: @escaping (_ prompt: PreparedPrompt, _ isPlan: Bool) -> LLMRequest,
        store: ModelContext
    ) {
        guard !isRunning, !jobs.isEmpty else { return }
        self.sequenceID = sequenceID
        self.jobs = jobs
        problems = []
        finishedCount = 0
        isRunning = true
        begin(.plan)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let answer = AIMarkdown.normalize(try await self.write(request(plan, true), provider: provider).text)
                let outline = SequencePlan(answer: answer, program: program, offeredQuestions: offeredQuestions)
                for (index, original) in jobs.enumerated() {
                    var job = original
                    job.context.program = job.context.program.completed(by: outline.choices[job.context.number] ?? ProgramChoice())
                    try Task.checkCancellation()
                    self.begin(.seance(index))
                    let answer = try await self.write(request(try prompt(job, outline.text), false), provider: provider)
                    try Task.checkCancellation()
                    self.save(answer.text, truncated: answer.truncated, for: job, program: program, in: store)
                    self.finishedCount += 1
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.problems.append(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            self.isRunning = false
        }
    }

    private func begin(_ step: Step) {
        self.step = step
        isThinking = false
        startedAt = Date()
    }

    private func write(_ request: LLMRequest, provider: any LLMProvider) async throws -> (text: String, truncated: Bool) {
        var text = "", truncated = false
        for try await event in provider.guardedEventStream(for: request) {
            try Task.checkCancellation()
            switch event {
            case .thinking: isThinking = true
            case let .text(chunk):
                isThinking = false
                text += chunk
            case let .finished(stopped): truncated = stopped
            }
        }
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.invalidResponse("le modèle n'a rien écrit. Réessayez")
        }
        return (text, truncated)
    }

    private func save(_ answer: String, truncated: Bool, for job: Job, program: SchoolProgram?, in store: ModelContext) {
        let name = "Séance \(job.context.number)"
        do {
            guard let seance = try store.fetch(FetchDescriptor<Seance>()).first(where: { $0.id == job.seanceID }) else {
                problems.append("\(name) : elle a été supprimée.")
                return
            }
            guard seance.content == job.text else {
                problems.append("\(name) : vous l'avez modifiée pendant la rédaction, votre texte est conservé.")
                return
            }
            let (title, body) = AIMarkdown.splitTitle(AIMarkdown.normalize(answer))
            // Le texte officiel est recopié par Calliope, pas par l'IA.
            seance.replaceContent(with: program?.writing(job.context.program, into: body) ?? body)
            // Un choix fait pendant la rédaction passe avant.
            if program != nil, seance.programChoice.isEmpty { seance.programChoice = job.context.program }
            if let title, seance.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { seance.title = title }
            try store.save()
            if program != nil, job.context.program.skills.isEmpty {
                problems.append("\(name) : l'IA n'a pas choisi de compétences. Choisissez-les depuis la page de la séquence.")
            }
            if truncated {
                problems.append("\(name) : texte coupé, la limite de longueur est atteinte (Réglages › Modèle).")
            }
        } catch {
            problems.append("\(name) : \(error.localizedDescription)")
        }
    }

    /// Les séances déjà écrites sont gardées.
    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        dismiss()
    }

    /// Referme le bandeau une fois tout terminé.
    func dismiss() {
        guard !isRunning else { return }
        jobs = []
        problems = []
        sequenceID = nil
    }
}

/// Bandeau en bas de la fenêtre : avancement, puis résultat.
struct StructuringBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.structuring
        if !model.jobs.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                if model.isRunning {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(progressText(model, now: timeline.date))
                    }
                    Spacer()
                    Button("Arrêter") { model.stop() }
                } else {
                    Image(systemName: model.problems.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(model.problems.isEmpty ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        if model.problems.isEmpty { Text("\(model.finishedCount) séance(s) structurée(s). Relisez-les avant le cours.") }
                        ForEach(model.problems, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer()
                    Button("OK") { model.dismiss() }
                }
            }
            .font(.callout)
            .padding(10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func progressText(_ model: StructuringModel, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(model.startedAt ?? now)))
        let activity = model.isThinking ? "le modèle réfléchit, " : ""
        switch model.step {
        case .plan:
            return "Plan de la séquence (\(activity)\(seconds) s)"
        case let .seance(index):
            return "Rédaction de la séance \(model.jobs[index].context.number), \(index + 1) sur \(model.jobs.count) (\(activity)\(seconds) s)"
        }
    }
}
#endif
