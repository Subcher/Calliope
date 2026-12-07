import Foundation

/// État de l'autorisation d'accès au micro.
public enum MicrophoneAuthorization: Sendable, Equatable {
    case authorized
    case denied
    case notDetermined
}

public enum AudioCaptureError: Error, LocalizedError, Equatable {
    case permissionDenied
    case noInputDevice
    case engine(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "L'accès au micro est refusé. Autorisez Calliope dans Réglages Système › Confidentialité et sécurité › Micro."
        case .noInputDevice:
            return "Aucun micro n'est disponible."
        case let .engine(message):
            return "Erreur audio : \(message)"
        }
    }
}

/// Capture audio : produit des échantillons 16 kHz mono (format attendu par Whisper).
public protocol AudioRecording: AnyObject, Sendable {
    /// Démarre la capture. Le flux reçoit les échantillons au fil de l'eau (pour la VAD et le niveau).
    func start() throws -> AsyncStream<[Float]>
    /// Arrête la capture et renvoie tout l'enregistrement.
    func stop() -> [Float]
}

#if os(macOS)
import AVFoundation

/// Capture du micro avec `AVAudioEngine`, convertie en 16 kHz mono Float32.
public final class MicrophoneRecorder: AudioRecording, @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000

    // Accès protégé par `lock` : le tap audio s'exécute sur un thread temps réel d'AVFoundation.
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var recorded: [Float] = []
    private var continuation: AsyncStream<[Float]>.Continuation?

    public init() {}

    public static var authorization: MicrophoneAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// Demande l'autorisation (affiche la boîte de dialogue système la première fois).
    public static func requestAuthorization() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start() throws -> AsyncStream<[Float]> {
        guard Self.authorization == .authorized else { throw AudioCaptureError.permissionDenied }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.noInputDevice
        }
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.engine("conversion vers 16 kHz impossible")
        }

        let (stream, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(64))
        lock.lock()
        self.engine = engine
        self.converter = converter
        self.recorded = []
        self.recorded.reserveCapacity(Int(Self.targetSampleRate) * 60)
        self.continuation = continuation
        lock.unlock()

        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.handle(buffer, targetFormat: targetFormat)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            continuation.finish()
            throw AudioCaptureError.engine(error.localizedDescription)
        }
        return stream
    }

    public func stop() -> [Float] {
        lock.lock()
        let engine = self.engine
        let continuation = self.continuation
        let samples = recorded
        self.engine = nil
        self.converter = nil
        self.continuation = nil
        self.recorded = []
        lock.unlock()

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        continuation?.finish()
        return samples
    }

    private func handle(_ buffer: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        lock.lock()
        guard let converter else { lock.unlock(); return }
        lock.unlock()

        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var conversionError: NSError?
        converter.convert(to: output, error: &conversionError) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard conversionError == nil, let channel = output.floatChannelData?[0], output.frameLength > 0 else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))

        lock.lock()
        recorded.append(contentsOf: samples)
        let continuation = self.continuation
        lock.unlock()
        continuation?.yield(samples)
    }
}
#endif
