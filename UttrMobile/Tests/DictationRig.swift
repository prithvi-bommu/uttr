import Foundation
@testable import UttrMobile

@MainActor
final class FakeMic: MicCapturing {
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

final class FakeStream: StreamingTranscriptionSession, @unchecked Sendable {
    let providerName = "fake"
    let result: Result<String, StreamingTranscriptionError>
    private(set) var appended = 0
    private(set) var isCancelled = false

    init(_ result: Result<String, StreamingTranscriptionError>) { self.result = result }

    func append(_ samples: [Float]) { appended += samples.count }
    func finish(timeout: TimeInterval) async throws -> String { try result.get() }
    func cancel() { isCancelled = true }
}

/// A dictation with a fake microphone, provider and text field.
@MainActor
final class Rig {
    let mic = FakeMic()
    let store = RecordingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    var stream: FakeStream?
    /// What the provider calls with new words.
    var hear: @Sendable (String) -> Void = { _ in }
    var uploads = 0
    var insertions = 0
    var upload: @MainActor () async throws -> String = { "uploaded" }
    var text = ""
    var field: UUID? = UUID()
    var isReady = true
    var finishOnPause = false
    var cleanup: TextCleanup?
    var cleanUp: @MainActor (String) async throws -> String = { $0 }
    var startTimeout = Duration.seconds(3)
    lazy var controller = DictationController(
        mic: mic,
        services: DictationServices(
            loadSetup: { [unowned self] in
                DictationSetup(readiness: .ready(.openAI), config: isReady ? CloudTranscriptionConfig() : nil,
                    cleanup: cleanup, finishOnPause: finishOnPause)
            },
            store: { [unowned self] in store },
            makeStream: { [unowned self] _, onWords in hear = onWords; return stream },
            upload: { [unowned self] _, _ in uploads += 1; return try await upload() },
            cleanUp: { [unowned self] text, _ in try await cleanUp(text) },
            didInsert: { [unowned self] in insertions += 1 },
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
