import Foundation
import Testing
@testable import Uttr

/// A scripted connection to the minutes server. Nothing here reaches the network.
private final class FakeMinutesSocket: MinutesSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var inbox: [String?] = []
    private var receiver: (@Sendable (URLSessionWebSocketTask.Message?) -> Void)?
    private var audio = Data()
    private var endings: [String] = []
    private var closes = 0
    private let onEnd: String?

    /// `onEnd` answers the end of the recording; nil hangs up instead.
    init(ready: Bool = true, onEnd: String? = nil) {
        self.onEnd = onEnd
        if ready { inbox.append(#"{"type":"ready"}"#) }
    }

    var received: Data { lock.withLock { audio } }
    var ends: [String] { lock.withLock { endings } }
    var isClosed: Bool { lock.withLock { closes > 0 } }

    func send(_ message: URLSessionWebSocketTask.Message, failed: @escaping @Sendable () -> Void) {
        switch message {
        case .data(let piece): lock.withLock { audio.append(piece) }
        case .string(let text):
            lock.withLock { endings.append(text) }
            deliver(onEnd)
        @unknown default: break
        }
    }

    func receive(_ done: @escaping @Sendable (URLSessionWebSocketTask.Message?) -> Void) {
        let next: String?? = lock.withLock {
            if inbox.isEmpty {
                receiver = done
                return nil
            }
            return inbox.removeFirst()
        }
        if let next { done(next.map { .string($0) }) }
    }

    func close() { lock.withLock { closes += 1 } }

    func deliver(_ text: String?) {
        let waiting = lock.withLock {
            defer { receiver = nil }
            if receiver == nil { inbox.append(text) }
            return receiver
        }
        waiting?(text.map { .string($0) })
    }
}

private final class Recorded<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Value] = []
    var values: [Value] { lock.withLock { items } }
    func add(_ value: Value) { lock.withLock { items.append(value) } }
}

@Suite("Sending minutes audio while talking", .timeLimit(.minutes(1)))
@MainActor
struct MinutesLiveUploadTests {
    private static let success = #"""
        {"type":"answer","status":200,"body":{"text":" live words ","seconds_charged":2,
        "balance":{"paid_seconds":598,"trial_seconds":0}}}
        """#

    private let server = FakeMinutesServer()
    private let outcomes = Recorded<MinutesTranscriber.Outcome>()
    private let opened = Recorded<URLRequest>()

    private func transcriber(_ socket: FakeMinutesSocket, token: String? = "token-a") -> MinutesTranscriber {
        server["a"] = .init(paid: 600)
        var client = MinutesClient(
            baseURL: minutesBase, headers: ["apikey": "publishable"], accessToken: { token }, http: server)
        client.openSocket = { [opened] request in
            opened.add(request)
            return socket
        }
        return MinutesTranscriber(
            client: client, knownStatus: { nil }, report: { [outcomes] in outcomes.add($0) })
    }

    /// Talks for this long, in pieces like the recorder's.
    private func talk(_ seconds: Double, into sink: LiveAudioSink?) {
        for _ in 0..<Int((seconds * 10).rounded()) { sink?(Array(repeating: 0.1, count: 2_400)) }
    }

    @Test("the audio is already there on release, and nothing is uploaded")
    func live() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        talk(2, into: transcriber.beginSending())

        #expect(try await transcriber.transcribeRecording(minutesAudio(seconds: 2)) == "live words")

        #expect(server.uploads.isEmpty)
        #expect(socket.received.count == 96_000)
        #expect(socket.ends == [#"{"type":"end","bytes":96000}"#])
        #expect(socket.isClosed)
        #expect(outcomes.values == [.transcribed(MinutesBalance(paidSeconds: 598, trialSeconds: 0))])
        let request = try #require(opened.values.first)
        #expect(request.url?.absoluteString == "wss://minutes.test/functions/v1/minutes/stream")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-a")
        #expect(request.value(forHTTPHeaderField: "apikey") == "publishable")
    }

    @Test("a short recording is padded as an upload would be")
    func short() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        talk(0.5, into: transcriber.beginSending())
        _ = try await transcriber.transcribeRecording(minutesAudio(seconds: 1))
        #expect(socket.received.count == 48_000)
        #expect(server.uploads.isEmpty)
    }

    @Test("if the connection is lost, the same dictation is uploaded with the same ID")
    func lost() async throws {
        let socket = FakeMinutesSocket()
        let transcriber = transcriber(socket)
        talk(2, into: transcriber.beginSending())

        #expect(try await transcriber.transcribeRecording(minutesAudio(seconds: 2)) == "piece 1")

        let live = opened.values.first?.value(forHTTPHeaderField: "x-uttr-request-id")
        #expect(live != nil)
        #expect(server.uploads.map { $0.value(forHTTPHeaderField: "x-uttr-request-id")?.lowercased() } == [live])
        #expect(outcomes.values.count == 1)
    }

    @Test("a server without live sending, or one that never answers, means an upload", arguments: [true, false])
    func noConnection(hangsUp: Bool) async throws {
        let socket = FakeMinutesSocket(ready: false)
        if hangsUp { socket.deliver(nil) }
        let transcriber = transcriber(socket)
        talk(2, into: transcriber.beginSending())
        #expect(try await transcriber.transcribeRecording(minutesAudio(seconds: 2)) == "piece 1")
        #expect(socket.ends.isEmpty)
        #expect(socket.received.isEmpty)
    }

    @Test("a refusal is reported and not tried again as an upload")
    func refused() async throws {
        let socket = FakeMinutesSocket(onEnd: #"{"type":"answer","status":402,"body":{"error":"no_minutes"}}"#)
        let transcriber = transcriber(socket)
        talk(2, into: transcriber.beginSending())
        await #expect(throws: MinutesError.noMinutes) {
            try await transcriber.transcribeRecording(minutesAudio(seconds: 2))
        }
        #expect(server.uploads.isEmpty)
        #expect(outcomes.values == [.failed(.noMinutes, charged: false)])
    }

    @Test("a recording that did not all get sent is uploaded")
    func incomplete() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        talk(1.5, into: transcriber.beginSending())
        #expect(try await transcriber.transcribeRecording(minutesAudio(seconds: 3)) == "piece 1")
        #expect(socket.ends.isEmpty)
    }

    @Test("a recording past the limit is uploaded after the release")
    func long() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        let sink = transcriber.beginSending()
        talk(1, into: sink)
        while socket.received.isEmpty { await Task.yield() }
        talk(MinutesLiveUpload.maxSeconds, into: sink)
        let seconds = MinutesLiveUpload.maxSeconds + 1
        #expect(try await transcriber.transcribeRecording(minutesAudio(seconds: seconds)) == "piece 1")
        #expect(socket.ends.isEmpty)
        #expect(socket.isClosed)
    }

    @Test("a cancelled dictation is closed without being finished")
    func cancelled() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        let coordinator = TranscriptionCoordinator(factory: MockEngineFactory())
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        coordinator.cloudTranscriberProvider = { transcriber }
        talk(1, into: coordinator.beginDictation())
        while socket.received.isEmpty { await Task.yield() }

        coordinator.cancelStreaming()

        while !socket.isClosed { await Task.yield() }
        #expect(socket.ends.isEmpty)
        #expect(server.uploads.isEmpty)
        #expect(outcomes.values.isEmpty)
    }

    @Test("the dictation that was sent is the one that is finished")
    func coordinator() async throws {
        let socket = FakeMinutesSocket(onEnd: Self.success)
        let transcriber = transcriber(socket)
        let coordinator = TranscriptionCoordinator(factory: MockEngineFactory())
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        coordinator.cloudTranscriberProvider = { transcriber }
        let sink = coordinator.beginDictation()
        coordinator.cloudTranscriberProvider = { nil }
        talk(2, into: sink)
        #expect(try await coordinator.transcribe(minutesAudio(seconds: 2)) == "live words")
        #expect(coordinator.lastTranscriptionEngineID == .cloud)
    }
}
