import Foundation
import Testing
@testable import UttrMobile

@MainActor
private final class FakeMic: MicCapturing {
    var onEvent: (MicEvent) -> Void = { _ in }
    var starts = 0
    var isOn = false

    func start() { starts += 1; isOn = true }
    func stop() { isOn = false }

    func send(seconds: Double, amplitude: Int16 = 8000) {
        let samples = [Int16](repeating: amplitude, count: Int(seconds * 24_000))
        onEvent(.audio(samples.withUnsafeBytes { Data($0) }))
    }
}

private final class FakeStream: StreamingTranscriptionSession, @unchecked Sendable {
    let providerName = "fake"
    let result: Result<String, StreamingTranscriptionError>
    private(set) var appended = 0
    private(set) var isCancelled = false

    init(_ result: Result<String, StreamingTranscriptionError>) { self.result = result }

    func append(_ samples: [Float]) { appended += samples.count }
    func finish(timeout: TimeInterval) async throws -> String { try result.get() }
    func cancel() { isCancelled = true }
}

@MainActor
@Suite("DictationController")
struct DictationControllerTests {
    /// A dictation with a fake microphone, provider and text field.
    @MainActor
    private final class Rig {
        let mic = FakeMic()
        let store = RecordingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        var stream: FakeStream?
        var uploads = 0
        var upload: @MainActor () async throws -> String = { "uploaded" }
        var text = ""
        var field: UUID? = UUID()
        var isReady = true
        var startTimeout = Duration.seconds(3)
        lazy var controller = DictationController(
            mic: mic,
            services: DictationServices(
                loadSetup: { [unowned self] in
                    DictationSetup(readiness: .ready(.openAI), config: isReady ? CloudTranscriptionConfig() : nil)
                },
                store: { [unowned self] in store },
                makeStream: { [unowned self] _ in stream },
                upload: { [unowned self] _, _ in uploads += 1; return try await upload() },
                startTimeout: startTimeout, tail: .zero),
            target: DictationTarget(
                insert: { [unowned self] in text += $0 },
                deleteBackward: { [unowned self] in text.removeLast() },
                textBeforeCursor: { [unowned self] in text },
                documentID: { [unowned self] in field }))

        func tap() { controller.press(); controller.release() }

        func settle() async throws {
            for _ in 0..<400 where controller.phase == .transcribing || controller.phase == .starting {
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        func dictate(seconds: Double = 1) async throws {
            tap()
            mic.send(seconds: seconds)
            tap()
            try await settle()
        }
    }

    @Test("Tap, speak, tap: the streamed text is inserted and the recording deleted")
    func streamed() async throws {
        let rig = Rig()
        let stream = FakeStream(.success("Hello there."))
        rig.stream = stream
        rig.text = "Hi."
        rig.tap()
        #expect(rig.controller.phase == .starting)
        rig.mic.send(seconds: 1)
        #expect(rig.controller.phase == .listening)
        rig.tap()
        try await rig.settle()
        #expect(rig.text == "Hi. Hello there.")
        #expect(rig.uploads == 0)
        #expect(stream.appended == 24_000)
        #expect(!rig.mic.isOn)
        #expect(rig.store.unfinished() == nil)
        rig.controller.undo()
        #expect(rig.text == "Hi.")
    }

    @Test("A failed or empty stream uploads the recording instead", arguments: [
        Result<String, StreamingTranscriptionError>.failure(.timedOut), .success(""),
    ])
    func streamFallback(result: Result<String, StreamingTranscriptionError>) async throws {
        let rig = Rig()
        rig.stream = FakeStream(result)
        try await rig.dictate()
        #expect(rig.text == "uploaded")
    }

    @Test("Really saying thank you is kept")
    func thankYou() async throws {
        let rig = Rig()
        rig.upload = { "Thank you." }
        try await rig.dictate()
        #expect(rig.text == "Thank you.")
    }

    @Test("X inserts nothing and deletes the recording")
    func cancel() async throws {
        let rig = Rig()
        let stream = FakeStream(.success("no"))
        rig.stream = stream
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.controller.cancel()
        try await Task.sleep(for: .milliseconds(30))
        #expect(rig.controller.phase == .idle)
        #expect(rig.text.isEmpty)
        #expect(stream.isCancelled)
        #expect(!rig.mic.isOn)
        #expect(rig.store.unfinished() == nil)
    }

    @Test("X while transcribing ignores the late answer")
    func cancelTranscribing() async throws {
        let rig = Rig()
        rig.upload = { try? await Task.sleep(for: .milliseconds(40)); return "late" }
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.tap()
        try await Task.sleep(for: .milliseconds(15))
        rig.controller.cancel()
        try await Task.sleep(for: .milliseconds(80))
        #expect(rig.text.isEmpty)
        #expect(rig.controller.phase == .idle)
    }

    @Test("A second tap while starting is ignored")
    func secondTap() {
        let rig = Rig()
        rig.tap()
        rig.tap()
        #expect(rig.mic.starts == 1)
        #expect(rig.controller.phase == .starting)
        rig.controller.cancel()
    }

    @Test("Hold and release finishes; a quick tap keeps listening")
    func hold() async throws {
        let rig = Rig()
        let now = Date()
        rig.controller.press(at: now)
        rig.mic.send(seconds: 1)
        rig.controller.release(at: now + 1)
        try await rig.settle()
        #expect(rig.text == "uploaded")

        rig.controller.press(at: now)
        rig.mic.send(seconds: 1)
        rig.controller.release(at: now + 0.2)
        #expect(rig.controller.phase == .listening)
        rig.controller.cancel()
    }

    @Test("Silence is never sent, and says so")
    func silence() async throws {
        let rig = Rig()
        rig.tap()
        rig.mic.send(seconds: 1, amplitude: 0)
        rig.tap()
        try await rig.settle()
        #expect(rig.uploads == 0)
        #expect(rig.controller.notice != nil)
        #expect(rig.store.unfinished() == nil)
    }

    @Test("Stops by itself after 30 quiet seconds or five minutes", arguments: [
        [(1.0, Int16(8000)), (30, 0)], [(299, 8000), (1, 8000)],
    ])
    func limits(audio: [(Double, Int16)]) async throws {
        let rig = Rig()
        rig.tap()
        for (seconds, amplitude) in audio {
            #expect(rig.controller.phase != .transcribing)
            rig.mic.send(seconds: seconds, amplitude: amplitude)
        }
        #expect(rig.controller.phase == .transcribing)
        try await rig.settle()
        #expect(rig.text == "uploaded")
    }

    @Test("A failed upload keeps the recording, and Try again uses it")
    func retry() async throws {
        let rig = Rig()
        rig.upload = { throw URLError(.notConnectedToInternet) }
        try await rig.dictate()
        #expect(rig.controller.phase == .problem(.offline))
        #expect(rig.store.unfinished() != nil)
        rig.upload = { "second try" }
        rig.controller.retry()
        try await rig.settle()
        #expect(rig.text == "second try")
        #expect(rig.store.unfinished() == nil)
    }

    @Test("Closing the keyboard keeps the recording for a new keyboard")
    func keyboardCloses() async throws {
        let rig = Rig()
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.controller.disappeared()
        #expect(!rig.mic.isOn)
        #expect(rig.controller.phase == .problem(.unfinished))

        let next = DictationController(
            mic: FakeMic(),
            services: DictationServices(
                loadSetup: { DictationSetup(readiness: .needsFullAccess) }, store: { rig.store },
                makeStream: { _ in nil }, upload: { _, _ in "" }),
            target: DictationTarget(
                insert: { _ in }, deleteBackward: {}, textBeforeCursor: { nil }, documentID: { nil }))
        next.appeared()
        #expect(next.phase == .problem(.unfinished))
        next.dismiss()
        #expect(rig.store.unfinished() == nil)
    }

    @Test("Text is not put in a different field by itself")
    func fieldChanged() async throws {
        let rig = Rig()
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.field = UUID()
        rig.tap()
        try await rig.settle()
        #expect(rig.text.isEmpty)
        #expect(rig.controller.phase == .readyToInsert("uploaded"))
        rig.controller.insertReadyText()
        #expect(rig.text == "uploaded")
    }

    @Test("A call mid-dictation transcribes what was said")
    func interrupted() async throws {
        let rig = Rig()
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.mic.onEvent(.ended)
        try await rig.settle()
        #expect(rig.text == "uploaded")
    }

    @Test("A microphone that never starts, or is not allowed, says so")
    func microphoneProblems() async throws {
        let rig = Rig()
        rig.startTimeout = .milliseconds(20)
        rig.tap()
        try await rig.settle()
        guard case .problem(.microphoneFailed) = rig.controller.phase else {
            Issue.record("Expected a microphone problem, got \(rig.controller.phase)")
            return
        }
        #expect(rig.store.unfinished() == nil)
        rig.controller.dismiss()
        rig.tap()
        rig.mic.onEvent(.failed(.notAllowed))
        #expect(rig.controller.phase == .problem(.microphoneNotAllowed))
    }

    @Test("Without a key or consent nothing is recorded")
    func notReady() {
        let rig = Rig()
        rig.isReady = false
        rig.tap()
        #expect(rig.mic.starts == 0)
        #expect(rig.controller.phase == .idle)
    }

    @Test("Undo leaves other text alone")
    func undoIsSafe() {
        #expect(DictationController.canUndo(" new text", textBeforeCursor: "Old. new text"))
        #expect(DictationController.canUndo("One. Two sentences.", textBeforeCursor: "Two sentences."))
        #expect(!DictationController.canUndo("Done.", textBeforeCursor: "."))
        #expect(!DictationController.canUndo("new text", textBeforeCursor: "something else"))
    }
}
