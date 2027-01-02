import Foundation
import OSLog

/// Answers "is System Speech available here?" — injectable so unit tests can
/// simulate macOS 26+ without running on it.
protocol SystemSpeechAvailability: Sendable {
    var isSystemSpeechAvailable: Bool { get }
}

struct RuntimeSystemSpeechAvailability: SystemSpeechAvailability {
    var isSystemSpeechAvailable: Bool {
        RuntimeSystemSpeechClient.isAvailable
    }
}

/// Builds engines for the coordinator; injectable so tests can hand back mocks.
protocol TranscriptionEngineFactory: Sendable {
    func makeWhisperKitEngine(model: String) -> TranscriptionEngine
    func makeSystemSpeechEngine() -> TranscriptionEngine?
}

struct DefaultTranscriptionEngineFactory: TranscriptionEngineFactory {
    func makeWhisperKitEngine(model: String) -> TranscriptionEngine {
        WhisperKitEngine(model: model)
    }

    func makeSystemSpeechEngine() -> TranscriptionEngine? {
        guard RuntimeSystemSpeechClient.isAvailable else { return nil }
        return SpeechAnalyzerEngine()
    }
}

/// Selects and owns the active `TranscriptionEngine` per spec §8:
/// - `automatic`: WhisperKit. System Speech remains an explicit opt-in while
///   its runtime integration is validated on macOS 26.
/// - `systemSpeech`: System Speech, falling back to WhisperKit per dictation
/// - `whisperKit`: always WhisperKit
/// - `cloud`: audio goes to the cloud provider (Uttr Pro); WhisperKit is
///   prepared as the local fallback and used whenever the cloud provider is
///   unavailable (no Pro, no key) or a request fails.
/// Prepares the active engine asynchronously, republishes preparation state
/// for Settings, and invalidates on engine/model change.
@MainActor
@Observable
final class TranscriptionCoordinator {
    private(set) var preparationState: ModelPreparationState = .notPrepared
    private(set) var activeEngineID: TranscriptionEngineID?
    /// True when the user selected the cloud engine.
    private(set) var usesCloud = false
    /// Engine that produced the most recent transcript (for metrics).
    @ObservationIgnored private(set) var lastTranscriptionEngineID: TranscriptionEngineID?

    /// What the dictation in progress is for. AI Content never uses minutes.
    @ObservationIgnored private(set) var dictationMode: DictationMode = .dictation

    /// Returns the cloud transcriber when it may be used right now, or nil.
    /// The Uttr Pro gate lives in this closure (AppEnvironment), so it is
    /// re-checked on every dictation.
    @ObservationIgnored var cloudTranscriberProvider: @MainActor () -> CloudSpeechTranscribing? = { nil }

    /// Told which engine is transcribing right now (nil when done), so the
    /// recording indicator can show cloud and on-device work differently.
    /// Switches to `.onDevice` if a cloud request fails and falls back.
    @ObservationIgnored var onSourceChange: @MainActor (TranscriptionSource?) -> Void = { _ in }

    /// WhisperKit model behind `activeEngine`, to skip needless reloads.
    @ObservationIgnored private var activeWhisperModel: String?

    @ObservationIgnored private var activeEngine: TranscriptionEngine?
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private let factory: TranscriptionEngineFactory
    @ObservationIgnored private let connectionWarmer: ConnectionWarming
    @ObservationIgnored private let availability: SystemSpeechAvailability
    @ObservationIgnored private let logger = Logger(subsystem: "com.uttr.app", category: "transcription")

    init(
        factory: TranscriptionEngineFactory = DefaultTranscriptionEngineFactory(),
        availability: SystemSpeechAvailability = RuntimeSystemSpeechAvailability(),
        connectionWarmer: ConnectionWarming = ConnectionWarmer()
    ) {
        self.factory = factory
        self.connectionWarmer = connectionWarmer
        self.availability = availability
    }

    /// Resolves which engine the current settings select. Pure, synchronous —
    /// unit-testable without any engine work.
    func resolveEngineID(
        selection: TranscriptionEngineSelection
    ) -> TranscriptionEngineID {
        switch selection {
        case .whisperKit:
            return .whisperKit
        case .automatic, .cloud:
            return .whisperKit
        case .systemSpeech:
            if availability.isSystemSpeechAvailable, factory.makeSystemSpeechEngine() != nil {
                return .systemSpeech
            }
            logger.info("System Speech selected but unavailable — falling back to WhisperKit")
            return .whisperKit
        }
    }

    /// Applies settings: builds the selected engine if it changed and kicks off
    /// background preparation. Never blocks the caller.
    func configure(selection: TranscriptionEngineSelection, whisperModel: String) {
        usesCloud = selection == .cloud
        let resolved = resolveEngineID(selection: selection)

        // Switching between e.g. WhisperKit and Cloud keeps the same local
        // engine. Rebuilding it threw away the loaded model and reloaded it
        // from scratch (observed: 34 s), stalling the next dictation. Keep a
        // loaded or loading engine; a failed one is rebuilt (retry).
        let sameModel = resolved == .systemSpeech || whisperModel == activeWhisperModel
        if activeEngine != nil, resolved == activeEngineID, sameModel,
           preparationState == .ready || preparationState == .preparing {
            logger.info("Engine unchanged — keeping the loaded model")
            return
        }

        let engine: TranscriptionEngine
        switch resolved {
        case .systemSpeech:
            guard let systemEngine = factory.makeSystemSpeechEngine() else {
                configure(selection: .whisperKit, whisperModel: whisperModel)
                return
            }
            engine = systemEngine
        case .whisperKit, .cloud:
            // `.cloud` never resolves here (the local engine behind cloud is
            // WhisperKit); handled for exhaustiveness.
            engine = factory.makeWhisperKitEngine(model: whisperModel)
        }

        prepareTask?.cancel()
        activeEngine = engine
        activeEngineID = resolved
        activeWhisperModel = resolved == .whisperKit ? whisperModel : nil
        preparationState = .preparing

        prepareTask = Task { [weak self] in
            do {
                try await engine.prepare()
                guard !Task.isCancelled else { return }
                self?.preparationState = .ready
            } catch {
                guard !Task.isCancelled else { return }
                self?.preparationState = .failed(error.localizedDescription)
                self?.logger.error("Engine preparation failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Opens a live (streaming) transcription when one may be used now, or
    /// nil. The Uttr Pro, provider, key and on/off checks live in this closure
    /// (AppEnvironment), re-evaluated on every dictation.
    @ObservationIgnored var streamingSessionProvider: @MainActor () -> StreamingTranscriptionSession? = { nil }
    @ObservationIgnored private var activeStream: StreamingTranscriptionSession?
    /// Already receiving this dictation's audio; finishes it or uploads it.
    @ObservationIgnored private var sendingTranscriber: CloudSpeechTranscribing?

    /// How long to wait for the final live transcript after the key release
    /// before falling back to uploading the recording.
    static let streamFinishTimeout: TimeInterval = 6

    /// Called when recording starts: if this dictation will go to the
    /// cloud, open the provider's connection while the user speaks.
    func prepareForDictation() {
        guard usesCloud, let url = cloudTranscriberProvider()?.warmUpURL else { return }
        connectionWarmer.warm(url)
    }

    /// Called when recording starts. With live transcription available,
    /// opens the stream and returns where the recorder should send live
    /// audio; otherwise warms the upload connection and returns nil.
    func beginDictation(mode: DictationMode = .dictation) -> LiveAudioSink? {
        dictationMode = mode
        cancelStreaming()
        if usesCloud, let stream = streamingSessionProvider() {
            activeStream = stream
            return { [weak stream] samples in stream?.append(samples) }
        }
        if usesCloud, let cloud = cloudTranscriberProvider(), let sink = cloud.beginSending() {
            sendingTranscriber = cloud
            // In case it has to be uploaded after all.
            if let url = cloud.warmUpURL { connectionWarmer.warm(url) }
            return sink
        }
        prepareForDictation()
        return nil
    }

    /// Closes a live transcription that will not be used (cancelled,
    /// recorder failed, audio rejected).
    func cancelStreaming() {
        activeStream?.cancel()
        activeStream = nil
        sendingTranscriber?.cancelSending()
        sendingTranscriber = nil
    }

    /// Transcribes captured audio with the active engine.
    /// Throws `UttrError.engineNotReady` when no engine is configured/ready.
    func transcribe(_ audio: CapturedAudio) async throws -> String {
        defer { onSourceChange(nil) }
        if let stream = activeStream {
            activeStream = nil
            onSourceChange(.cloud(provider: stream.providerName))
            let start = Date()
            do {
                let text = try await stream.finish(timeout: Self.streamFinishTimeout)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                logger.info("Live transcription final \(ms, privacy: .public) ms after release")
                lastTranscriptionEngineID = .cloud
                return text
            } catch {
                if Task.isCancelled { throw CancellationError() }
                // The full recording is still here: upload it instead.
                logger.error(
                    "Live transcription failed, uploading instead: \(error.localizedDescription, privacy: .public)")
            }
        }
        let sending = sendingTranscriber
        sendingTranscriber = nil
        if !usesCloud { sending?.cancelSending() }
        if usesCloud, let cloud = sending ?? cloudTranscriberProvider() {
            onSourceChange(.cloud(provider: cloud.providerName))
            let start = Date()
            do {
                let text = try await cloud.transcribeRecording(audio)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                logger.info(
                    "Cloud transcription (\(cloud.providerName, privacy: .public)) in \(ms, privacy: .public) ms")
                lastTranscriptionEngineID = .cloud
                return text
            } catch {
                // A cancelled dictation must not fall through to a local run.
                if Task.isCancelled { throw CancellationError() }
                logger.error(
                    "Cloud transcription failed, using local engine: \(error.localizedDescription, privacy: .public)")
            }
        }
        return try await transcribeLocally(audio)
    }

    private func transcribeLocally(_ audio: CapturedAudio) async throws -> String {
        onSourceChange(.onDevice)
        guard let engine = activeEngine else { throw UttrError.engineNotReady }
        if preparationState != .ready {
            // A dictation can race ahead of first-time preparation; wait for
            // the in-flight prepare rather than failing the user's dictation.
            await prepareTask?.value
            guard preparationState == .ready else { throw UttrError.engineNotReady }
        }
        lastTranscriptionEngineID = engine.id
        return try await engine.transcribe(audio)
    }

    func cancelCurrentWork() async {
        await activeEngine?.cancelCurrentWork()
    }
}
