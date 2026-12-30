#if os(macOS)
import AppKit
import SwiftUI
import Observation
import AppLogic
import AudioService
import STTService

/// Dictée : micro → détection de silence → Whisper → texte inséré au curseur.
///
/// Un appui pour lancer, un appui pour arrêter :
/// - **bouton micro** ou ⇧⌘D, dans Calliope ;
/// - **touche fn / 🌐**, partout dans macOS.
/// Échap annule. Pendant l'écoute, une bordure verte lumineuse entoure les écrans.
///
/// Le texte va dans l'éditeur de Calliope s'il a le curseur ; sinon il est collé dans l'app
/// au premier plan (autorisation « Accessibilité » nécessaire).
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case listening
        case transcribing
    }

    private enum Target { case editor, frontApp }

    private(set) var phase: Phase = .idle
    /// Niveau du micro entre 0 et 1, pour l'indicateur.
    private(set) var level: Float = 0
    /// Whisper est-il prêt ? (préchargé au lancement ; environ 15 s.)
    private(set) var modelReady = false
    private(set) var modelProblem: String?
    /// Message affiché quelques secondes dans l'indicateur flottant.
    private(set) var message: String?

    @ObservationIgnored private let transcriber: WhisperKitTranscriber
    @ObservationIgnored var isModelDownloaded: @MainActor () -> Bool = { true }
    @ObservationIgnored private let editor: EditorProxy
    @ObservationIgnored private let recorder = MicrophoneRecorder()
    @ObservationIgnored private var detector = TapToggleDetector()
    @ObservationIgnored private var target: Target = .editor
    @ObservationIgnored private var audioTask: Task<Void, Never>?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var hud: DictationHUD!
    @ObservationIgnored private var glow: ScreenGlow!

    /// Sécurité si l'on oublie d'arrêter : la dictée se termine seule au bout de ce temps.
    static let maximumDuration: TimeInterval = 10 * 60

    init(transcriber: WhisperKitTranscriber, editor: EditorProxy) {
        self.transcriber = transcriber
        self.editor = editor
        hud = DictationHUD(controller: self)
        glow = ScreenGlow(controller: self)
    }

    // MARK: Commandes

    func preloadModel() {
        Task { try? await loadModel() }
    }

    /// Prépare le modèle ; le télécharge d'abord s'il n'est pas sur ce Mac.
    func loadModel() async throws {
        do {
            try await transcriber.prepare()
            modelReady = true
            modelProblem = nil
        } catch {
            modelProblem = error.localizedDescription
            throw error
        }
    }

    /// Bouton micro, ⇧⌘D ou appui sur fn : lance la dictée, ou l'arrête et transcrit.
    func toggle() {
        switch phase {
        case .idle: start()
        case .listening: Task { await finish() }
        case .transcribing: break
        }
    }

    /// Événements de la touche fn.
    func handleKey(_ input: TapToggleDetector.Input) {
        if detector.handle(input) { toggle() }
    }

    /// Échap pendant l'écoute : on jette l'enregistrement.
    func cancelIfListening() {
        guard phase == .listening else { return }
        cancel()
        show("Dictée annulée.", seconds: 2)
    }

    // MARK: Enregistrement

    private func start() {
        guard phase == .idle else { return }
        // Jamais de gros téléchargement sans l'avoir proposé.
        guard isModelDownloaded() else {
            show("Le modèle de dictée n'est pas installé : dans Calliope, menu Calliope › Vérifier l'installation.", seconds: 8)
            return
        }
        switch MicrophoneRecorder.authorization {
        case .authorized:
            break
        case .notDetermined:
            Task { _ = await MicrophoneRecorder.requestAuthorization() }
            show("Autorisez l'accès au micro, puis recommencez.")
            return
        case .denied:
            show(AudioCaptureError.permissionDenied.localizedDescription, seconds: 8)
            return
        }

        // Destination choisie au début : l'éditeur de Calliope s'il a le curseur, sinon l'app active.
        target = (NSApp.isActive && editor.isFocused) ? .editor : .frontApp

        let stream: AsyncStream<[Float]>
        do {
            stream = try recorder.start()
        } catch {
            show(error.localizedDescription, seconds: 6)
            return
        }
        message = nil
        phase = .listening
        refreshIndicators()

        let startedAt = Date()
        audioTask = Task { [weak self] in
            for await samples in stream {
                guard let self, !Task.isCancelled else { return }
                // -60 dB (silence) → 0 ; -15 dB (voix forte) → 1.
                self.level = max(0, min(1, (EnergyVAD.levelDB(samples) + 60) / 45))
                if Date().timeIntervalSince(startedAt) > Self.maximumDuration {
                    await self.finish()
                    return
                }
            }
        }
    }

    private func cancel() {
        guard phase == .listening else { return }
        audioTask?.cancel()
        audioTask = nil
        _ = recorder.stop()
        level = 0
        phase = .idle
        refreshIndicators()
    }

    private func finish() async {
        guard phase == .listening else { return }
        audioTask?.cancel()
        audioTask = nil
        let samples = recorder.stop()
        level = 0

        // On retire les silences de début et de fin (Whisper « invente » sur du silence).
        // Si la détection ne trouve rien mais que le son n'est pas muet, on transcrit tout :
        // mieux vaut une voix faible transcrite qu'une dictée perdue.
        let audio: [Float]
        if let range = EnergyVAD.speechRange(in: samples) {
            audio = Array(samples[range])
        } else if EnergyVAD.levelDB(samples) > -55 {
            audio = samples
        } else {
            phase = .idle
            show("Aucune parole détectée.")
            return
        }

        phase = .transcribing
        refreshIndicators()
        do {
            let text = try await transcriber.transcribe(audio)
            modelReady = true
            phase = .idle
            guard !text.isEmpty else {
                show("Rien n'a été compris.")
                return
            }
            await deliver(text)
        } catch {
            phase = .idle
            show(error.localizedDescription, seconds: 8)
        }
    }

    private func deliver(_ text: String) async {
        switch target {
        case .editor where editor.isAttached:
            editor.insertDictation(text)
            refreshIndicators()
        case .editor, .frontApp:
            if PasteInserter.isTrusted {
                refreshIndicators()
                await PasteInserter.paste(text)
            } else {
                PasteInserter.copy(text)
                show("Texte copié : collez-le avec ⌘V. Pour qu'il soit collé tout seul : bouton « Autoriser… » dans la fenêtre de Calliope.", seconds: 8)
            }
        }
    }

    // MARK: Indicateurs

    /// Pastille en haut de l'écran, et bordure verte pendant l'écoute.
    private func refreshIndicators() {
        hud.update()
        glow.setVisible(phase == .listening)
    }

    // MARK: Messages

    private func show(_ text: String, seconds: Double = 4) {
        message = text
        refreshIndicators()
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.message = nil
            self.refreshIndicators()
        }
    }
}

// MARK: - Touche fn

/// Surveille la touche fn / 🌐 (et Échap) dans toutes les apps et dans Calliope.
///
/// Les événements des autres apps ne sont transmis qu'avec l'autorisation « Accessibilité ».
/// On détecte fn par le changement de son indicateur dans les événements « modificateurs »,
/// plus fiable que le code de touche, qui varie selon les claviers.
@MainActor
final class FnKeyMonitor {
    var onInput: (@MainActor (TapToggleDetector.Input) -> Void)?
    var onEscape: (@MainActor () -> Void)?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var fnIsDown = false

    func start() {
        stop()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        fnIsDown = false
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let isDown = event.modifierFlags.contains(.function)
            if isDown != fnIsDown {
                fnIsDown = isDown
                onInput?(isDown ? .triggerDown(at: event.timestamp) : .triggerUp(at: event.timestamp))
            } else {
                // Un autre modificateur (⌘, ⌥, ⌃, ⇧) pendant l'appui : fn sert de modificateur.
                onInput?(.otherKey)
            }
        case .keyDown:
            if event.keyCode == 53 { onEscape?() } // Échap
            onInput?(.otherKey)
        default:
            break
        }
    }
}

// MARK: - Collage dans l'app active

@MainActor
enum PasteInserter {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Affiche la demande d'autorisation système (une seule fois par signature de l'app).
    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Efface l'autorisation Accessibilité enregistrée pour Calliope.
    ///
    /// Avec une signature « ad hoc », chaque recompilation est une nouvelle app pour macOS :
    /// la case reste cochée dans Réglages Système, mais pour l'ancienne version. Repartir de zéro
    /// permet d'autoriser la version actuelle.
    static func resetTrust() async {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "Accessibility", bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {}
        }.value
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Colle `text` au curseur de l'app active (⌘V simulé), puis remet le presse-papiers d'avant.
    static func paste(_ text: String) async {
        let pasteboard = NSPasteboard.general
        let saved = savedItems(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ourChange = pasteboard.changeCount
        // Touche V (code 9 : même position en AZERTY et en QWERTY).
        pressCommand(9)

        // On laisse à l'app le temps de lire le presse-papiers avant de le restaurer,
        // sauf si quelqu'un l'a modifié entre-temps.
        try? await Task.sleep(for: .milliseconds(600))
        if pasteboard.changeCount == ourChange, !saved.isEmpty {
            pasteboard.clearContents()
            pasteboard.writeObjects(saved)
        }
    }

    /// Texte sélectionné dans l'app active, lu avec un ⌘C simulé ; le presse-papiers est remis comme avant.
    static func copySelection() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = savedItems(of: pasteboard)
        let before = pasteboard.changeCount
        // Touche C (code 8 : même position en AZERTY et en QWERTY).
        pressCommand(8)
        for _ in 0..<10 where pasteboard.changeCount == before {
            try? await Task.sleep(for: .milliseconds(50))
        }
        // Rien n'a été copié : pas de sélection.
        guard pasteboard.changeCount != before else { return nil }
        let text = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        if !saved.isEmpty { pasteboard.writeObjects(saved) }
        return text
    }

    private static func savedItems(of pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private static func pressCommand(_ key: CGKeyCode) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Indicateur flottant

/// Petite pastille en haut de l'écran : « Je vous écoute… », « Transcription… », messages.
/// Elle ne prend jamais le focus : on peut dicter dans une autre app.
@MainActor
final class DictationHUD {
    private unowned let controller: DictationController
    private var panel: NSPanel?

    init(controller: DictationController) {
        self.controller = controller
    }

    func update() {
        let visible = controller.phase != .idle || controller.message != nil
        if visible {
            show()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func show() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if let screen = NSScreen.main {
            let size = panel.frame.size
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 12))
        }
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 64),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: DictationHUDView(controller: controller))
        return panel
    }
}

struct DictationHUDView: View {
    let controller: DictationController

    var body: some View {
        HStack(spacing: 10) {
            switch controller.phase {
            case .listening:
                Image(systemName: "mic.fill").foregroundStyle(.red)
                LevelMeter(level: controller.level)
                Text("Je vous écoute…")
                Text("fn : terminer · échap : annuler").foregroundStyle(.secondary)
            case .transcribing:
                ProgressView().controlSize(.small)
                Text(controller.modelReady ? "Transcription…" : "Préparation du modèle de dictée…")
            case .idle:
                if let message = controller.message {
                    Image(systemName: "info.circle")
                    Text(message).lineLimit(2)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LevelMeter: View {
    let level: Float

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Float(index) / 8 < level ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: 6 + CGFloat(index) * 1.5)
            }
        }
        .animation(.linear(duration: 0.08), value: level)
    }
}
#endif
