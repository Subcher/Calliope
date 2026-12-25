#if os(macOS)
import SwiftUI
import SwiftData
import Observation
import CalliopeCore
import LevelService
import LLMService
import Persistence

/// Adaptations en cours : une séance et un groupe à la fois (un modèle local ne gagne rien à en
/// traiter plusieurs ensemble).
///
/// Tout est copié au lancement : supprimer une séance ou un groupe pendant ce temps est sans danger.
@MainActor
@Observable
final class AdaptationModel {
    struct Job: Identifiable {
        enum State: Equatable {
            case waiting, running, done
            case truncated
            case failed(String)
        }

        let id = UUID()
        let seanceID: UUID
        let seanceLabel: String
        let master: String
        let group: LevelGroupDescription
        let context: SeanceContext?
        /// Texte de la version existante au lancement, pour ne pas écraser une retouche faite entre-temps.
        let previous: ContentFingerprint?
        var state: State = .waiting
    }

    private(set) var jobs: [Job] = []
    /// Texte de l'adaptation en cours, au fil de l'eau.
    private(set) var partialText = ""
    private(set) var isThinking = false
    private(set) var startedAt: Date?
    private(set) var isRunning = false

    @ObservationIgnored private var task: Task<Void, Never>?

    var current: Job? { jobs.first { $0.state == .running } }
    var finishedCount: Int { jobs.filter { $0.state != .waiting && $0.state != .running }.count }

    /// Messages à montrer à la fin (échecs, réponses coupées), sans répétition.
    var problems: [String] {
        var messages: [String] = []
        for job in jobs {
            let message: String
            switch job.state {
            case let .failed(reason): message = "\(job.seanceLabel), \(job.group.name) : \(reason)"
            case .truncated: message = "\(job.seanceLabel), \(job.group.name) : texte coupé, la limite de longueur est atteinte (Réglages › Modèle)."
            default: continue
            }
            messages.append(message)
        }
        return messages
    }

    func isAdapting(seance: UUID, group: UUID) -> Bool {
        isRunning && jobs.contains { $0.seanceID == seance && $0.group.id == group && ($0.state == .waiting || $0.state == .running) }
    }

    func start(_ newJobs: [Job], adapter: @escaping (SeanceContext?) -> VariantAdapter, store: ModelContext) {
        guard !isRunning, !newJobs.isEmpty else { return }
        jobs = newJobs
        isRunning = true
        task = Task { [weak self] in
            for index in newJobs.indices {
                guard let self, !Task.isCancelled else { return }
                await self.run(index, adapter: adapter(newJobs[index].context), store: store)
            }
            guard let self, !Task.isCancelled else { return }
            self.isRunning = false
        }
    }

    private func run(_ index: Int, adapter: VariantAdapter, store: ModelContext) async {
        jobs[index].state = .running
        partialText = ""
        isThinking = false
        startedAt = Date()
        let job = jobs[index]
        do {
            for try await event in adapter.adapt(master: job.master, to: job.group) {
                guard !Task.isCancelled else { return }
                switch event {
                case .started, .failed: break
                case .thinking: isThinking = true
                case let .delta(_, text):
                    isThinking = false
                    partialText += text
                case let .finished(variant):
                    if let problem = save(variant, for: job, in: store) {
                        jobs[index].state = .failed(problem)
                    } else {
                        jobs[index].state = variant.truncated ? .truncated : .done
                    }
                }
            }
            if !Task.isCancelled, jobs[index].state == .running { jobs[index].state = .failed("réponse interrompue.") }
        } catch {
            guard !Task.isCancelled else { return }
            jobs[index].state = .failed(error.localizedDescription)
        }
    }

    /// Enregistre la version ; renvoie un message si ce n'est pas possible.
    private func save(_ generated: GeneratedVariant, for job: Job, in store: ModelContext) -> String? {
        do {
            guard let seance = try store.fetch(FetchDescriptor<Seance>()).first(where: { $0.id == job.seanceID }),
                  let group = try store.fetch(FetchDescriptor<GroupeNiveau>()).first(where: { $0.id == job.group.id })
            else { return "la séance ou le groupe a été supprimé." }
            let variant: Variante
            if let existing = seance.variante(for: group) {
                guard ContentFingerprint(existing.content) == job.previous else {
                    return "cette version a été modifiée pendant l'adaptation, vos changements sont conservés."
                }
                variant = existing
            } else {
                variant = Variante()
                store.insert(variant)
                variant.groupe = group
                seance.variantes.append(variant)
            }
            variant.apply(generated)
            try store.save()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Les versions déjà terminées sont gardées.
    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        jobs = []
        partialText = ""
    }

    /// Referme le bandeau une fois tout terminé.
    func dismiss() {
        guard !isRunning else { return }
        jobs = []
    }
}

// MARK: - Bouton « Adapter »

/// Menu du bouton « Adapter » : pour quels groupes, cette séance ou toute la séquence.
struct AdaptPopover: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    let seance: Seance
    let groups: [GroupeNiveau]
    let onStart: (_ firstGroup: UUID) -> Void
    let onEditGroups: () -> Void

    @State private var excluded: Set<UUID> = []
    @State private var wholeSequence = false
    @State private var overwrites = false

    private struct Target {
        let seance: Seance
        let group: GroupeNiveau
    }

    var body: some View {
        let targets = targets
        let retouched = targets.filter(isRetouched)
        let kept = overwrites ? targets : targets.filter { !isRetouched($0) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Adapter avec l'IA").font(.headline)

            if groups.isEmpty {
                Text("Aucun groupe de niveau pour l'instant.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(groups) { group in
                        Toggle(isOn: included(group)) {
                            Text(group.name.isEmpty ? "Sans nom" : group.name)
                            if !group.hasRules {
                                Text("Consigne à écrire dans les réglages").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .disabled(!group.hasRules)
                    }
                }
            }
            Button("Modifier les groupes et leurs consignes…", action: onEditGroups).buttonStyle(.link)

            if let sequence = seance.sequence, sequence.seances.count > 1 {
                Picker("Adapter", selection: $wholeSequence) {
                    Text("Cette séance").tag(false)
                    Text("Toute la séquence").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if !retouched.isEmpty {
                Toggle("Remplacer aussi \(retouched.count) version(s) que vous avez retouchée(s)", isOn: $overwrites)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text(summary(kept.count, skipped: retouched.count, hasText: !targets.isEmpty))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Adapter") {
                    guard let first = kept.first else { return }
                    app.adapt(kept.map { ($0.seance, $0.group) }, in: context)
                    onStart(first.group.id)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(kept.isEmpty || app.isBusy)
            }
        }
        .padding(16)
        .frame(width: 440)
    }

    private var targets: [Target] {
        let seances = wholeSequence ? seance.sequence?.orderedSeances ?? [seance] : [seance]
        let chosen = groups.filter { $0.hasRules && !excluded.contains($0.id) }
        return seances.filter(\.hasText).flatMap { seance in chosen.map { Target(seance: seance, group: $0) } }
    }

    private func isRetouched(_ target: Target) -> Bool {
        let status = VariantSync.status(of: target.seance.variante(for: target.group)?.snapshot, master: target.seance.content)
        return VariantSync.decisionForExplicitAdapt(status) == .askBeforeOverwriting
    }

    private func summary(_ count: Int, skipped: Int, hasText: Bool) -> String {
        if app.adaptation.isRunning { return "Une adaptation est déjà en cours." }
        if app.assistant.isRunning { return "L'assistant est en train de répondre : attendez la fin." }
        if app.structuring.isRunning { return "Les séances sont en train d'être structurées : attendez la fin." }
        guard hasText else { return "Rien à adapter : choisissez un groupe et écrivez d'abord la séance." }
        guard count > 0 else { return "Vos versions retouchées sont conservées : il n'y a rien d'autre à adapter." }
        let versions = count == 1 ? "1 version à écrire" : "\(count) versions à écrire, l'une après l'autre"
        return "\(versions), quelques minutes chacune. L'original n'est jamais modifié."
    }

    private func included(_ group: GroupeNiveau) -> Binding<Bool> {
        Binding(
            get: { group.hasRules && !excluded.contains(group.id) },
            set: { isOn in
                if isOn { excluded.remove(group.id) } else { excluded.insert(group.id) }
            }
        )
    }
}

extension GroupeNiveau {
    var hasRules: Bool { !levelDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension Seance {
    var hasText: Bool { !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// MARK: - Avancement

/// Bandeau en bas de l'éditeur : avancement, puis problèmes éventuels.
struct AdaptationBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let adaptation = app.adaptation
        if !adaptation.jobs.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                if adaptation.isRunning {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(progressText(adaptation, now: timeline.date)).monospacedDigit()
                    }
                    Spacer()
                    Button("Arrêter") { adaptation.stop() }
                } else {
                    let problems = adaptation.problems
                    Image(systemName: problems.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(problems.isEmpty ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(problems.isEmpty ? "Adaptation terminée. Relisez chaque version avant de l'utiliser." : "Adaptation terminée, avec des problèmes :")
                        ForEach(Array(problems.prefix(5).enumerated()), id: \.offset) { Text($0.element).foregroundStyle(.secondary) }
                    }
                    .textSelection(.enabled)
                    Spacer()
                    Button("OK") { adaptation.dismiss() }
                }
            }
            .font(.callout)
            .padding(10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func progressText(_ adaptation: AdaptationModel, now: Date) -> String {
        guard let job = adaptation.current else { return "Adaptation…" }
        let seconds = max(0, Int(now.timeIntervalSince(adaptation.startedAt ?? now)))
        let step = adaptation.isThinking ? "le modèle réfléchit" : adaptation.partialText.isEmpty ? "préparation" : "rédaction"
        return "Adaptation \(adaptation.finishedCount + 1) sur \(adaptation.jobs.count) : \(job.seanceLabel), \(job.group.name) (\(step), \(seconds) s)"
    }
}

// MARK: - Onglets

/// Onglets au-dessus du texte : l'original, puis une version par groupe.
struct VersionTabs: View {
    @Environment(AppModel.self) private var app
    let seance: Seance
    let groups: [GroupeNiveau]
    @Binding var selection: UUID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tab("Original", id: nil, status: .upToDate, isAdapting: false)
                ForEach(groups) { group in
                    tab(
                        group.name.isEmpty ? "Sans nom" : group.name,
                        id: group.id,
                        status: VariantSync.status(of: seance.variante(for: group)?.snapshot, master: seance.content),
                        isAdapting: app.adaptation.isAdapting(seance: seance.id, group: group.id)
                    )
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 4)
    }

    private func tab(_ title: String, id: UUID?, status: VariantStatus, isAdapting: Bool) -> some View {
        let isSelected = selection == id
        return Button {
            selection = id
        } label: {
            HStack(spacing: 5) {
                Text(title).fontWeight(isSelected ? .semibold : .regular)
                if isAdapting {
                    ProgressView().controlSize(.mini)
                } else if status == .masterChanged || status == .masterChangedAndEditedByHand {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).imageScale(.small)
                }
            }
            .foregroundStyle(status == .missing && !isSelected ? .secondary : .primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip(status))
    }

    private func tooltip(_ status: VariantStatus) -> String {
        switch status {
        case .missing: "Pas encore adaptée pour ce groupe"
        case .upToDate: ""
        case .editedByHand: "Retouchée à la main"
        case .masterChanged, .masterChangedAndEditedByHand: "L'original a changé depuis cette adaptation"
        }
    }
}
#endif
