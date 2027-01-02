import Foundation
import OSLog

/// What is used of a WebSocket, so that tests need no network.
protocol MinutesSocket: Sendable {
    func send(_ message: URLSessionWebSocketTask.Message, failed: @escaping @Sendable () -> Void)
    /// The next message, or nil once the connection is over.
    func receive(_ done: @escaping @Sendable (URLSessionWebSocketTask.Message?) -> Void)
    func close()
}

struct URLSessionMinutesSocket: MinutesSocket {
    private let task: URLSessionWebSocketTask

    init(request: URLRequest) {
        task = URLSession.shared.webSocketTask(with: request)
        task.resume()
    }

    func send(_ message: URLSessionWebSocketTask.Message, failed: @escaping @Sendable () -> Void) {
        task.send(message) { if $0 != nil { failed() } }
    }

    func receive(_ done: @escaping @Sendable (URLSessionWebSocketTask.Message?) -> Void) {
        task.receive { done(try? $0.get()) }
    }

    func close() { task.cancel(with: .normalClosure, reason: nil) }
}

/// Sends one dictation to Uttr's server while it is being spoken, so that there
/// is nothing left to upload when the key is released. The server throws the
/// audio away unless `finish` says it is complete.
///
/// Anything that goes wrong before the server answers makes `finish` return nil:
/// upload the recording instead, with the same request ID.
///
/// Thread-safety: all state lives on `queue`; `append` only hops onto it.
final class MinutesLiveUpload: @unchecked Sendable {
    /// The server takes 95 seconds. Longer recordings are uploaded afterwards.
    static let maxSeconds: TimeInterval = 90
    /// How long a slow connection may still take to open after the key release.
    static let readyGrace: TimeInterval = 1

    private enum State {
        case idle, connecting, ready, ended
        case over(Answer)
    }

    private enum Answer {
        case transcript(MinutesTranscript)
        case refused(MinutesError)
        case uploadInstead
    }

    private let queue = DispatchQueue(label: "com.uttr.minutes-live-upload")
    private let logger = Logger(subsystem: "com.uttr.app", category: "transcription")
    private let request: URLRequest
    private let accessToken: MinutesClient.AccessToken
    private let openSocket: @Sendable (URLRequest) -> any MinutesSocket

    private var state = State.idle
    private var socket: (any MinutesSocket)?
    private var pending: [Data] = []
    private var bytes = 0
    private var wantsEnd = false
    private var waiting: CheckedContinuation<Answer, Never>?

    init(
        request: URLRequest, accessToken: @escaping MinutesClient.AccessToken,
        openSocket: @escaping @Sendable (URLRequest) -> any MinutesSocket
    ) {
        self.request = request
        self.accessToken = accessToken
        self.openSocket = openSocket
    }

    func start() {
        queue.async { [self] in
            guard case .idle = state else { return }
            state = .connecting
            Task {
                let token = try? await accessToken()
                queue.async { self.connect(token: token ?? nil) }
            }
        }
    }

    /// Mono samples at `CapturedAudio.liveSampleRate`.
    func append(_ samples: [Float]) {
        queue.async { [self] in
            switch state {
            case .connecting, .ready: break
            case .idle, .ended, .over: return
            }
            guard !wantsEnd else { return }
            let piece = RealtimeTranscriptionProtocol.pcm16(samples)
            bytes += piece.count
            guard sentSeconds <= Self.maxSeconds else { return resolve(.uploadInstead) }
            if case .ready = state { send(.data(piece)) } else { pending.append(piece) }
        }
    }

    /// The server's answer, or nil to upload the recording instead. Throws when
    /// the server refused, or may still be working on it.
    func finish(seconds: TimeInterval, timeout: TimeInterval) async throws -> MinutesTranscript? {
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                queue.async { [self] in end(seconds: seconds, timeout: timeout, waiting) }
            }
        } onCancel: {
            cancel()
        }
        try Task.checkCancellation()
        switch answer {
        case .transcript(let transcript): return transcript
        case .refused(let error): throw error
        case .uploadInstead: return nil
        }
    }

    func cancel() {
        queue.async { [self] in resolve(.uploadInstead) }
    }

    // MARK: - Private (on `queue`)

    private var sentSeconds: TimeInterval {
        Double(bytes) / 2 / CapturedAudio.liveSampleRate
    }

    private func connect(token: String?) {
        guard case .connecting = state else { return }
        // The upload says why there is no token.
        guard let token else { return resolve(.uploadInstead) }
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        socket = openSocket(request)
        receiveNext()
    }

    private func end(seconds: TimeInterval, timeout: TimeInterval, _ continuation: CheckedContinuation<Answer, Never>) {
        switch state {
        case .over(let answer):
            continuation.resume(returning: answer)
            return
        case .idle, .ended:
            continuation.resume(returning: .uploadInstead)
            return
        case .connecting, .ready:
            break
        }
        waiting = continuation
        // The recording is the truth: if less of it was sent, upload it.
        let isShort = sentSeconds < AudioPolicy.minimumDecodeWindow
        guard bytes > 0, isShort || sentSeconds > seconds - 0.3 else { return resolve(.uploadInstead) }
        if isShort {
            // As `AudioPolicy.rightPadded` does for an upload.
            let missing = AudioPolicy.minimumDecodeWindow - sentSeconds
            append(silence: Int((missing * CapturedAudio.liveSampleRate).rounded(.up)))
        }
        wantsEnd = true
        if case .ready = state {
            sendEnd()
        } else {
            queue.asyncAfter(deadline: .now() + Self.readyGrace) { [self] in
                if case .connecting = state { resolve(.uploadInstead) }
            }
        }
        // The server may still finish it, so it is not tried again.
        queue.asyncAfter(deadline: .now() + timeout) { [self] in resolve(.refused(.timedOut)) }
    }

    private func append(silence samples: Int) {
        let piece = Data(count: samples * 2)
        bytes += piece.count
        if case .ready = state { send(.data(piece)) } else { pending.append(piece) }
    }

    private func sendEnd() {
        state = .ended
        send(.string(#"{"type":"end","bytes":\#(bytes)}"#))
    }

    private func send(_ message: URLSessionWebSocketTask.Message) {
        socket?.send(message) { [weak self] in
            guard let self else { return }
            queue.async { self.resolve(.uploadInstead) }
        }
    }

    private func receiveNext() {
        socket?.receive { [weak self] message in
            guard let self else { return }
            queue.async {
                guard let message else { return self.resolve(.uploadInstead) }
                self.handle(message)
                if case .over = self.state { return }
                self.receiveNext()
            }
        }
    }

    private struct Message: Decodable {
        let type: String
        let status: Int?
    }

    private struct Success: Decodable {
        let body: MinutesTranscript
    }

    private struct Failure: Decodable {
        let body: [String: String]
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        guard case .string(let text) = message,
              let parsed = try? JSONDecoder().decode(Message.self, from: Data(text.utf8)) else { return }
        switch (parsed.type, state) {
        case ("ready", .connecting):
            state = .ready
            pending.forEach { send(.data($0)) }
            pending = []
            if wantsEnd { sendEnd() }
        case ("answer", .ended):
            let data = Data(text.utf8)
            let status = parsed.status ?? 0
            if status != 200 {
                let code = (try? JSONDecoder().decode(Failure.self, from: data))?.body["error"]
                resolve(.refused(MinutesError(code: code, status: status)))
            } else if let success = try? JSONDecoder().decode(Success.self, from: data) {
                resolve(.transcript(success.body))
            } else {
                resolve(.refused(.unexpected(status: status)))
            }
        default:
            break
        }
    }

    private func resolve(_ answer: Answer) {
        if case .over = state { return }
        if case .uploadInstead = answer, waiting != nil {
            logger.info("Minutes: uploading the recording after the key release instead")
        }
        state = .over(answer)
        pending = []
        socket?.close()
        socket = nil
        waiting?.resume(returning: answer)
        waiting = nil
    }
}
