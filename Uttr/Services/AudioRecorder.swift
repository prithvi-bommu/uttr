import AVFoundation
import Accelerate
import Foundation
import OSLog

/// Abstraction over microphone capture so the dictation flow is fully testable
/// without a real microphone.
protocol AudioRecording: Sendable {
    /// Begins capture. Throws `UttrError.audioCaptureFailed` if the engine
    /// cannot start (missing permission surfaces here as well).
    func startRecording() async throws
    /// Ends capture and returns everything captured since start, normalized
    /// to mono Float32 at 16 kHz. Never writes to disk.
    func stopRecording() async -> CapturedAudio
    /// Discards any in-flight capture without producing audio.
    func cancelRecording() async
    /// Instantaneous input level (RMS, 0...~1) of the most recent audio
    /// buffer. 0 when not recording. Drives the recording indicator waveform.
    func currentAudioLevel() async -> Float
    /// Prepares capture ahead of the next recording so the key press starts
    /// recording sooner. Never starts the microphone.
    func prewarm() async
    /// Also deliver the next recording live to `sink` (nil: no live audio).
    /// Set before `startRecording()`; cleared when the recording ends.
    func setLiveAudioSink(_ sink: LiveAudioSink?) async
}

extension AudioRecording {
    func prewarm() async {}
    func setLiveAudioSink(_ sink: LiveAudioSink?) async {}
}

extension AudioRecording {
    func currentAudioLevel() async -> Float { 0 }
}

/// Validation policy from spec §8, refined for accuracy:
/// - Reject only genuinely-too-short captures (accidental key taps) below
///   `minimumDuration`; deliberate short words are kept and padded (below).
/// - Use RMS energy rather than peak amplitude to decide "no usable audio",
///   so quiet-but-real speech is no longer discarded on a single loud click.
/// - Cap at 10 minutes (enforced by the controller's timer). The cap guards
///   against a stuck hotkey or a forgotten toggle; 10 min is the longest clip
///   every cloud provider accepts once split into chunks (`CloudAudioChunker`).
/// Usable-but-short clips are zero-padded up to `minimumDecodeWindow` by
/// `rightPadded(_:)` so the decoder always sees a full analysis window
/// instead of dropping or garbling the dictation.
enum AudioPolicy {
    /// Below this we assume an accidental tap, not intentional dictation.
    static let minimumDuration: TimeInterval = 0.15
    static let maximumDuration: TimeInterval = 600
    /// Clips shorter than this (seconds) are right-padded with silence before
    /// decoding so short dictations aren't lost.
    static let minimumDecodeWindow: TimeInterval = 1.0
    /// RMS energy below this is treated as silence/no usable audio. RMS tracks
    /// perceived loudness far better than peak amplitude, so a brief transient
    /// no longer rescues an otherwise-silent buffer and quiet speech is kept.
    static let silenceRMSThreshold: Float = 0.001

    enum Verdict: Equatable {
        case usable
        case tooShort
        case noUsableAudio
    }

    static func evaluate(_ audio: CapturedAudio) -> Verdict {
        if audio.duration < minimumDuration { return .tooShort }
        if rootMeanSquare(audio.samples) < silenceRMSThreshold { return .noUsableAudio }
        return .usable
    }

    /// Root-mean-square energy of the samples, computed with vDSP.
    static func rootMeanSquare(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        return rms
    }

    /// Returns `audio` right-padded with trailing silence up to
    /// `minimumDecodeWindow`. Longer clips are returned unchanged.
    static func rightPadded(_ audio: CapturedAudio) -> CapturedAudio {
        guard audio.sampleRate > 0 else { return audio }
        let minimumSamples = Int(minimumDecodeWindow * audio.sampleRate)
        guard audio.samples.count < minimumSamples else { return audio }
        var padded = audio.samples
        padded.append(contentsOf:
            [Float](repeating: 0, count: minimumSamples - audio.samples.count))
        return CapturedAudio(samples: padded, sampleRate: audio.sampleRate)
    }
}

/// Lock-protected sample accumulator shared between the audio tap callback
/// (real-time thread) and the recorder actor. Conversion to 16 kHz mono
/// Float32 happens synchronously inside the tap so no non-Sendable AVFoundation
/// object ever crosses a concurrency boundary.
private final class CaptureState: @unchecked Sendable {
    /// Optional second conversion for live streaming (24 kHz).
    struct Live {
        let converter: AVAudioConverter
        let format: AVAudioFormat
        let sink: LiveAudioSink
    }

    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let live: Live?
    private let targetFormat: AVAudioFormat
    private var samples: [Float] = []
    private var latestLevel: Float = 0
    private let logger = Logger(subsystem: "com.uttr.app", category: "audio")

    init(converter: AVAudioConverter, targetFormat: AVAudioFormat, live: Live? = nil) {
        self.converter = converter
        self.targetFormat = targetFormat
        self.live = live
        samples.reserveCapacity(Int(targetFormat.sampleRate * 30))
    }

    /// Called on the audio render thread by the input tap.
    func consume(_ buffer: AVAudioPCMBuffer) {
        if let live, let liveOut = Self.convert(buffer, with: live.converter, to: live.format),
           let liveChannel = liveOut.floatChannelData?[0] {
            live.sink(Array(UnsafeBufferPointer(start: liveChannel, count: Int(liveOut.frameLength))))
        }

        guard let out = Self.convert(buffer, with: converter, to: targetFormat),
              let channel = out.floatChannelData?[0] else { return }
        // Cheap per-buffer level for the recording indicator: one vDSP call,
        // no allocation — safe on the render thread.
        var rms: Float = 0
        vDSP_rmsqv(channel, 1, &rms, vDSP_Length(out.frameLength))
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        latestLevel = rms
        lock.unlock()
    }

    /// Converts one tap buffer; nil (and logged) on failure.
    private static func convert(
        _ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up) + 16)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        var fed = false
        var conversionError: NSError?
        converter.convert(to: out, error: &conversionError) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if let conversionError {
            Logger(subsystem: "com.uttr.app", category: "audio")
                .error("Buffer conversion failed: \(conversionError.localizedDescription, privacy: .public)")
            return nil
        }
        return out
    }

    func currentLevel() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return latestLevel
    }

    func drain() -> [Float] {
        lock.lock()
        defer {
            samples = []
            lock.unlock()
        }
        return samples
    }
}

/// AVAudioEngine-backed recorder. Installs an input-node tap on start, buffers
/// converted samples in memory, and tears the tap down on stop/cancel.
/// All work happens off the main actor.
actor AVAudioEngineRecorder: AudioRecording {
    private let logger = Logger(subsystem: "com.uttr.app", category: "audio")

    private var engine: AVAudioEngine?
    private var captureState: CaptureState?
    /// An engine whose input node is already set up, waiting for the next
    /// key press. Creating the input node took most of the ~110 ms between
    /// key press and recording. It is not running: nothing is captured and
    /// the microphone indicator stays off until `startRecording()`.
    private var preparedEngine: AVAudioEngine?
    private var configurationObserver: NSObjectProtocol?

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: CapturedAudio.requiredSampleRate,
        channels: 1,
        interleaved: false
    )!

    /// Live audio receiver for the next recording (streaming transcription).
    private var liveSink: LiveAudioSink?

    /// 24 kHz mono for the live stream; nil only if AVFoundation rejects it,
    /// in which case the recording simply is not streamed.
    private static let liveFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: CapturedAudio.liveSampleRate,
        channels: 1,
        interleaved: false
    )

    func startRecording() async throws {
        guard engine == nil else { return } // already recording; controller prevents this

        let engine = takePreparedEngine() ?? AVAudioEngine()
        let input = engine.inputNode
        let nativeFormat = input.outputFormat(forBus: 0)

        guard nativeFormat.sampleRate > 0, nativeFormat.channelCount > 0 else {
            throw UttrError.audioCaptureFailed(
                underlying: NSError(
                    domain: "com.uttr.app.audio", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "No usable audio input device"]))
        }

        guard let converter = AVAudioConverter(from: nativeFormat, to: Self.targetFormat) else {
            throw UttrError.audioCaptureFailed(
                underlying: NSError(
                    domain: "com.uttr.app.audio", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Cannot convert input format"]))
        }

        // A separate converter for the live stream: properly filtered
        // resampling to 24 kHz rather than upsampling the 16 kHz copy.
        var live: CaptureState.Live?
        if let sink = liveSink, let liveFormat = Self.liveFormat,
           let liveConverter = AVAudioConverter(from: nativeFormat, to: liveFormat) {
            live = CaptureState.Live(converter: liveConverter, format: liveFormat, sink: sink)
        }
        let state = CaptureState(converter: converter, targetFormat: Self.targetFormat, live: live)
        input.installTap(onBus: 0, bufferSize: 4096, format: nativeFormat) { buffer, _ in
            state.consume(buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw UttrError.audioCaptureFailed(underlying: error)
        }

        self.engine = engine
        self.captureState = state
        logger.info("Recording started (native \(nativeFormat.sampleRate, privacy: .public) Hz)")
    }

    func stopRecording() async -> CapturedAudio {
        let samples = tearDown()
        schedulePrewarm()
        let audio = CapturedAudio(samples: samples, sampleRate: CapturedAudio.requiredSampleRate)
        logger.info("Recording stopped: \(String(format: "%.2f", audio.duration), privacy: .public)s captured")
        return audio
    }

    func cancelRecording() async {
        _ = tearDown()
        schedulePrewarm()
        logger.info("Recording cancelled")
    }

    func currentAudioLevel() async -> Float {
        captureState?.currentLevel() ?? 0
    }

    func setLiveAudioSink(_ sink: LiveAudioSink?) async {
        liveSink = sink
    }

    func prewarm() async {
        // Only with microphone access already granted: touching the input
        // node must never be what triggers the permission prompt.
        guard engine == nil, preparedEngine == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        else { return }

        let prepared = AVAudioEngine()
        _ = prepared.inputNode
        // A device change (e.g. AirPods connecting) makes this engine stale.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: prepared, queue: nil
        ) { [weak self] _ in
            Task { await self?.discardPreparedEngine() }
        }
        preparedEngine = prepared
    }

    // MARK: - Private

    /// Prepares the next engine after this call returns, off the path of
    /// the recording that just ended.
    private func schedulePrewarm() {
        Task { [weak self] in await self?.prewarm() }
    }

    /// Hands the prepared engine to a new recording (nil if none is ready).
    private func takePreparedEngine() -> AVAudioEngine? {
        let prepared = preparedEngine
        discardPreparedEngine()
        return prepared
    }

    private func discardPreparedEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        preparedEngine = nil
    }

    private func tearDown() -> [Float] {
        liveSink = nil
        guard let engine else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let samples = captureState?.drain() ?? []
        self.engine = nil
        self.captureState = nil
        return samples
    }
}
