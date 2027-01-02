import Foundation

enum TranscriptionEngineID: String, Sendable {
    case systemSpeech
    case whisperKit
    case cloud
}

/// In-memory captured audio. Mono Float32 PCM at 16 kHz — the exact format
/// WhisperKit's `transcribe(audioArrays:)` consumes (ADR-004). There is
/// deliberately no file URL: audio never touches disk in the dictation path.
struct CapturedAudio: Sendable, Equatable {
    static let requiredSampleRate: Double = 16_000

    let samples: [Float]
    let sampleRate: Double

    var duration: TimeInterval {
        guard sampleRate > 0 else { return 0 }
        return Double(samples.count) / sampleRate
    }
}

/// Receives live audio while recording: mono Float32 at
/// `CapturedAudio.liveSampleRate`, in render-sized chunks (~85 ms). Called on
/// the audio thread, so it must only hand the chunk off.
typealias LiveAudioSink = @Sendable ([Float]) -> Void

extension CapturedAudio {
    /// Sample rate of the live stream (OpenAI's realtime API accepts 24 kHz).
    static let liveSampleRate: Double = 24_000
}

/// A streaming transcription in progress: audio is appended while the user
/// speaks; `finish` commits it and returns the final transcript.
protocol StreamingTranscriptionSession: AnyObject, Sendable {
    var providerName: String { get }
    /// Live chunks at `CapturedAudio.liveSampleRate`. Non-blocking.
    func append(_ samples: [Float])
    /// Commits the audio and waits for the final transcript.
    func finish(timeout: TimeInterval) async throws -> String
    /// Closes the connection without a transcript (cancel, rejected audio).
    func cancel()
}

protocol TranscriptionEngine: Sendable {
    var id: TranscriptionEngineID { get }
    func prepare() async throws
    func transcribe(_ audio: CapturedAudio) async throws -> String
    func cancelCurrentWork() async
}

/// Which kind of engine is transcribing a dictation right now.
enum TranscriptionSource: Equatable, Sendable {
    case onDevice
    case cloud(provider: String)
}

/// Cloud speech-to-text provider (Uttr Pro). Unlike `TranscriptionEngine`
/// there is nothing to prepare: each call uploads the captured audio.
protocol CloudSpeechTranscribing: Sendable {
    var providerName: String { get }
    /// The provider's host, opened while the user speaks so the upload
    /// does not wait for a fresh HTTPS connection. nil: no warm-up.
    var warmUpURL: URL? { get }
    /// Starts sending the recording while the user speaks. Returns where the
    /// recorder should send live audio, or nil if this uploads afterwards.
    func beginSending() -> LiveAudioSink?
    /// The recording begun with `beginSending` will not be transcribed.
    func cancelSending()
    /// One request's worth of audio.
    func transcribe(_ audio: CapturedAudio) async throws -> String
    /// A whole dictation, however long.
    func transcribeRecording(_ audio: CapturedAudio) async throws -> String
}

extension CloudSpeechTranscribing {
    var warmUpURL: URL? { nil }
    func beginSending() -> LiveAudioSink? { nil }
    func cancelSending() {}

    func transcribeRecording(_ audio: CapturedAudio) async throws -> String {
        try await CloudAudioChunker.transcribe(audio, using: self)
    }
}

/// Observable download/readiness state for the active local model,
/// surfaced in Transcription settings.
enum ModelPreparationState: Equatable, Sendable {
    case notPrepared
    case preparing
    case ready
    case failed(String)

    var statusText: String {
        switch self {
        case .notPrepared: "Not downloaded"
        case .preparing: "Downloading / preparing…"
        case .ready: "Ready"
        case .failed(let message): "Failed: \(message)"
        }
    }
}
