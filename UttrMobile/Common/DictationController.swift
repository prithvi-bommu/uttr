import Foundation
import Observation

/// The text field being dictated into.
@MainActor
struct DictationTarget {
    var insert: (String) -> Void
    var deleteBackward: () -> Void
    var textBeforeCursor: () -> String?
    /// Changes when the user moves to another field.
    var documentID: () -> UUID?
}

/// What the controller needs from outside, replaceable in tests.
@MainActor
struct DictationServices {
    var loadSetup: () -> DictationSetup
    var store: () -> RecordingStore?
    /// The closure gets new words while the user speaks, from any thread.
    var makeStream: (CloudTranscriptionConfig, @escaping @Sendable (String) -> Void) -> StreamingTranscriptionSession?
    var upload: (URL, CloudTranscriptionConfig) async throws -> String
    var cleanUp: (String, TextCleanup) async throws -> String = { try await $1.run($0) }
    /// Opens the connection cleanup will need while the user is speaking.
    var warmCleanup: (TextCleanup) -> Void = { _ in }
    var startTimeout: Duration = .seconds(3)
    /// Audio still on its way when the user taps finish.
    var tail: Duration = .milliseconds(150)
    var streamTimeout: TimeInterval = 8
}

/// Runs one dictation at a time: record, transcribe, insert.
@MainActor
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case starting
        case listening
        case transcribing
        case problem(DictationProblem)
        /// The user moved to another field, so they choose where it goes.
        case readyToInsert(String)
    }

    static let maximumDuration: TimeInterval = 300
    static let silenceLimit: TimeInterval = 30
    /// "Finish when I pause": this much quiet, then a ring that fills up.
    static let pauseBeforeRing: TimeInterval = 4
    static let ringDuration: TimeInterval = 1
    /// A press at least this long is "hold to talk" and finishes on release.
    static let holdDuration: TimeInterval = 0.5
    /// More than fits in the keyboard's three lines.
    static let heardLength = 200

    private(set) var phase = Phase.idle
    private(set) var level = 0.0
    /// 0...1 while about to finish by itself. Talking sets it back to 0.
    private(set) var pauseProgress = 0.0
    private(set) var isCleaningUp = false
    /// The last words heard, to show while listening. Never inserted: the final
    /// transcript is.
    private(set) var heard = ""
    private(set) var transcribingSince = Date.distantPast
    /// A short remark shown while idle, such as "Didn't catch anything".
    private(set) var notice: String?
    private(set) var undoText: String?

    var isBusy: Bool { [.starting, .listening, .transcribing].contains(phase) }

    @ObservationIgnored private let mic: MicCapturing
    @ObservationIgnored private let services: DictationServices
    @ObservationIgnored private let target: DictationTarget
    @ObservationIgnored private var config: CloudTranscriptionConfig?
    @ObservationIgnored private var cleanup: TextCleanup?
    @ObservationIgnored private var finishOnPause = false
    @ObservationIgnored private var recording: Recording?
    @ObservationIgnored private var file: FileHandle?
    @ObservationIgnored private var stream: StreamingTranscriptionSession?
    @ObservationIgnored private var meter = SpeechMeter()
    @ObservationIgnored private var startedIn: UUID?
    @ObservationIgnored private var isVisible = true
    @ObservationIgnored private var pressBegan: Date?
    @ObservationIgnored private var pressStartedDictation = false
    @ObservationIgnored private var startTimer: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(mic: MicCapturing, services: DictationServices, target: DictationTarget) {
        self.mic = mic
        self.services = services
        self.target = target
        mic.onEvent = { [weak self] in self?.handle($0) }
    }

    // MARK: - What the user does

    /// Finger down on the microphone, check mark or wave.
    func press(at now: Date = Date()) {
        guard pressBegan == nil else { return }
        pressBegan = now
        pressStartedDictation = phase == .idle
        if pressStartedDictation { start() }
    }

    func release(at now: Date = Date()) {
        guard let began = pressBegan else { return }
        pressBegan = nil
        if !pressStartedDictation {
            finish()
        } else if now.timeIntervalSince(began) >= Self.holdDuration {
            if phase == .starting {
                discard()
                notice = "Hold until the wave appears, then speak"
            } else {
                finish()
            }
        }
    }

    /// One tap, for VoiceOver.
    func toggle() {
        if phase == .idle { start() } else { finish() }
    }

    /// X: throws the recording away and inserts nothing.
    func cancel() {
        guard isBusy else { return }
        discard()
    }

    /// Discard or Close on a message.
    func dismiss() {
        guard !isBusy else { return }
        discard()
    }

    func retry() {
        let setup = services.loadSetup()
        guard case .problem(let problem) = phase, problem.hasRecording, recording != nil,
              let config = setup.config else { return }
        self.config = config
        cleanup = setup.cleanup
        startedIn = target.documentID()
        beginTranscribing()
        // A recording found on disk was never measured, so do not second-guess it.
        work = Task { await transcribe(trustText: true) }
    }

    func insertReadyText() {
        guard case .readyToInsert(let text) = phase else { return }
        insert(text)
    }

    func undo() {
        guard let text = undoText else { return }
        undoText = nil
        guard Self.canUndo(text, textBeforeCursor: target.textBeforeCursor()) else { return }
        for _ in text { target.deleteBackward() }
    }

    func keyPressed() {
        undoText = nil
        notice = nil
    }

    // MARK: - Recording

    private func start() {
        let setup = services.loadSetup()
        guard let config = setup.config else { return }
        do {
            guard let store = services.store() else { throw CocoaError(.fileNoSuchFile) }
            let recording = try store.create()
            self.recording = recording
            file = try FileHandle(forWritingTo: recording.url)
        } catch {
            discard()
            phase = .problem(.storageFailed(error.localizedDescription))
            return
        }
        self.config = config
        cleanup = setup.cleanup
        finishOnPause = setup.finishOnPause
        meter = SpeechMeter()
        level = 0
        notice = nil
        undoText = nil
        startedIn = target.documentID()
        phase = .starting
        stream = services.makeStream(config) { [weak self, recording] words in
            // The main queue keeps the pieces in order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.hear(words, in: recording) }
            }
        }
        if let cleanup { services.warmCleanup(cleanup) }
        mic.start()
        startTimer = Task { [weak self, services] in
            try? await Task.sleep(for: services.startTimeout)
            guard !Task.isCancelled else { return }
            self?.fail(.microphoneFailed("no sound arrived"))
        }
    }

    /// Words can arrive after their dictation ended; those are dropped.
    private func hear(_ words: String, in recording: Recording?) {
        guard phase == .listening, let recording, recording.url == self.recording?.url else { return }
        heard = String((heard + words.replacing("\n", with: " ")).suffix(Self.heardLength))
    }

    private func handle(_ event: MicEvent) {
        switch event {
        case .started:
            break
        case .audio(let data):
            receive(data)
        case .ended:
            if phase == .listening { finish() } else { fail(.microphoneFailed("it was interrupted")) }
        case .failed(.notAllowed):
            fail(.microphoneNotAllowed)
        case .failed(.other(let name)):
            fail(.microphoneFailed(name))
        }
    }

    private func receive(_ data: Data) {
        // `file` stays open through the tail after the user taps finish.
        guard let file, isBusy else { return }
        do {
            try file.write(contentsOf: data)
        } catch {
            fail(.storageFailed(error.localizedDescription))
            return
        }
        let samples = Self.samples(data)
        stream?.append(samples)
        level = SpeechMeter.displayLevel(rms: meter.add(samples))
        if phase == .starting {
            startTimer?.cancel()
            phase = .listening
        }
        guard phase == .listening else { return }
        pauseProgress = currentPauseProgress
        if meter.duration >= Self.maximumDuration || meter.silence >= Self.silenceLimit || pauseProgress >= 1 {
            finish()
        }
    }

    /// Only after something was said, and never while the user holds to talk.
    private var currentPauseProgress: Double {
        guard finishOnPause, meter.heardSpeech, pressBegan == nil else { return 0 }
        return min(1, max(0, (meter.silence - Self.pauseBeforeRing) / Self.ringDuration))
    }

    private func finish() {
        guard phase == .listening else { return }
        beginTranscribing()
        work = Task { [services] in
            try? await Task.sleep(for: services.tail)
            guard !Task.isCancelled else { return }
            stopRecording()
            guard meter.isUsable else {
                nothingHeard()
                return
            }
            await transcribe(trustText: meter.heardSpeech)
        }
    }

    private func beginTranscribing() {
        phase = .transcribing
        pauseProgress = 0
        transcribingSince = Date()
    }

    private func stopRecording() {
        startTimer?.cancel()
        mic.stop()
        try? file?.close()
        file = nil
    }

    /// The microphone or storage gave up. Nothing useful was recorded.
    private func fail(_ problem: DictationProblem) {
        guard phase == .starting || phase == .listening else { return }
        // A finger still down belongs to the recording that just failed.
        pressBegan = nil
        discard()
        phase = .problem(problem)
    }

    private func discard() {
        work?.cancel()
        work = nil
        stopRecording()
        stream?.cancel()
        stream = nil
        recording?.delete()
        recording = nil
        config = nil
        cleanup = nil
        isCleaningUp = false
        heard = ""
        level = 0
        pauseProgress = 0
        phase = .idle
    }

    // MARK: - Text

    private func transcribe(trustText: Bool) async {
        guard let config, let recording else { return }
        do {
            var text = ""
            if let stream {
                // A failed stream is not worth a message: the recording is uploaded instead.
                text = (try? await stream.finish(timeout: services.streamTimeout)) ?? ""
                self.stream = nil
            }
            guard !Task.isCancelled else { return }
            if text.isEmpty { text = try await services.upload(recording.url, config) }
            guard !Task.isCancelled else { return }
            // The filter drops phrases models invent for silence, such as "thank
            // you", which is also something people really dictate.
            text = trustText
                ? text.trimmingCharacters(in: .whitespacesAndNewlines) : HallucinationFilter.clean(text)
            var remark: String?
            if !text.isEmpty { (text, remark) = await cleanedUp(text) }
            guard !Task.isCancelled else { return }
            deliver(text, remark: remark)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .problem(.from(error, provider: config.provider))
        }
    }

    /// Cleanup is a bonus: if it fails, the words go in as heard, with a remark.
    private func cleanedUp(_ text: String) async -> (String, String?) {
        guard let cleanup else { return (text, nil) }
        isCleaningUp = true
        defer { isCleaningUp = false }
        do {
            return (try await services.cleanUp(text, cleanup), nil)
        } catch {
            return (text, TextCleanup.remark(for: error, provider: cleanup.provider))
        }
    }

    private func deliver(_ text: String, remark: String?) {
        if text.isEmpty {
            nothingHeard()
        } else if isVisible, target.documentID() == startedIn {
            insert(text)
        } else {
            phase = .readyToInsert(text)
        }
        if let remark { notice = remark }
    }

    private func insert(_ text: String) {
        let spaced = Self.needsSpace(after: target.textBeforeCursor()) ? " " + text : text
        target.insert(spaced)
        discard()
        undoText = spaced
    }

    private func nothingHeard() {
        discard()
        notice = "Didn\u{2019}t catch anything"
    }
}

// MARK: - Keyboard coming and going

extension DictationController {
    func appeared() {
        isVisible = true
        if phase == .idle, let left = services.store()?.unfinished() {
            recording = left
            phase = .problem(.unfinished)
        }
    }

    func disappeared() {
        isVisible = false
        pressBegan = nil
        undoText = nil
        notice = nil
        switch phase {
        case .starting:
            discard()
        case .listening:
            stopRecording()
            stream?.cancel()
            stream = nil
            if meter.isUsable { phase = .problem(.unfinished) } else { discard() }
        default:
            break
        }
    }
}

// MARK: - Pure helpers

extension DictationController {
    static func samples(_ data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<raw.count / 2).map {
                Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768
            }
        }
    }

    static func needsSpace(after text: String?) -> Bool {
        guard let last = text?.last else { return false }
        return !last.isWhitespace && !"([{\u{201C}\u{2018}\"/@#".contains(last)
    }

    /// Undo only if the text is still right before the cursor. Apps may report
    /// just the end of what comes before it.
    static func canUndo(_ text: String, textBeforeCursor: String?) -> Bool {
        guard let before = textBeforeCursor, !before.isEmpty else { return false }
        return before.hasSuffix(text) || (before.count >= 8 && text.hasSuffix(before))
    }
}
