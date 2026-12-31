import Foundation
import OSLog

enum StreamingTranscriptionError: LocalizedError, Equatable {
    case timedOut
    case server(String)
    case connection(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .timedOut: "Live transcription did not finish in time."
        case .server(let message): "Live transcription failed: \(message)"
        case .connection(let message): "Live transcription connection failed: \(message)"
        case .cancelled: "Live transcription was cancelled."
        }
    }
}

/// Opens a live transcription for the configured provider, or nil when
/// streaming is off, the provider has no streaming support here yet, or no
/// key is set. The caller (AppEnvironment) also checks Uttr Pro.
enum StreamingTranscriberFactory {
    ///
    /// `onWords` gets each new piece of text while the user is still speaking,
    /// in order, on a background queue. The final transcript may differ.
    static func make(
        config: CloudTranscriptionConfig, onWords: (@Sendable (String) -> Void)? = nil
    ) -> StreamingTranscriptionSession? {
        guard config.streaming, config.provider == .openAI else { return nil }
        let key = config.openAI.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return OpenAIRealtimeSession(apiKey: key, onWords: onWords)
    }
}

/// Wire format of OpenAI's Realtime API in transcription mode
/// (`wss://api.openai.com/v1/realtime?intent=transcription`). Pure, so the
/// JSON and audio encoding are unit-tested without a connection.
enum RealtimeTranscriptionProtocol {
    static let endpoint = "wss://api.openai.com/v1/realtime?intent=transcription"
    /// OpenAI's low-latency streaming model (deltas as speech arrives).
    static let model = "gpt-live-transcribe"

    /// First client event. Server VAD is off: the key release decides
    /// where the audio ends (we send the commit).
    static func sessionUpdate(model: String = model) -> String {
        json([
            "type": "session.update",
            "session": [
                "type": "transcription",
                "audio": [
                    "input": [
                        "format": ["type": "audio/pcm", "rate": Int(CapturedAudio.liveSampleRate)],
                        "transcription": ["model": model],
                        "turn_detection": NSNull(),
                    ],
                ],
            ],
        ])
    }

    static func append(_ samples: [Float]) -> String {
        json(["type": "input_audio_buffer.append", "audio": pcm16(samples).base64EncodedString()])
    }

    static let commit = #"{"type":"input_audio_buffer.commit"}"#

    /// Raw little-endian 16-bit PCM, no header (what the API expects).
    static func pcm16(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
            var value = Int16(clamped * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        return data
    }

    enum ServerEvent: Equatable {
        case sessionUpdated
        case delta(String)
        case completed(String)
        case failed(String)
        case other(String)
    }

    static func parse(_ text: String) -> ServerEvent {
        guard
            let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            let type = json["type"] as? String
        else { return .failed("unreadable server event") }

        switch type {
        case "session.updated":
            return .sessionUpdated
        case "conversation.item.input_audio_transcription.delta":
            return .delta(json["delta"] as? String ?? "")
        case "conversation.item.input_audio_transcription.completed":
            return .completed((json["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        case "conversation.item.input_audio_transcription.failed", "error":
            let error = json["error"] as? [String: Any]
            return .failed(error?["message"] as? String ?? type)
        default:
            return .other(type)
        }
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }
}

/// One dictation streamed to OpenAI. Opened when the key goes down: audio
/// is queued until the session is configured, then sent as it arrives; on
/// release `finish` commits and waits for the final transcript. One session
/// per dictation (OpenAI's guide uses one manual turn per session).
///
/// Thread-safety: all state lives on `queue`; `append` only hops onto it,
/// so the audio thread never encodes or sends.
final class OpenAIRealtimeSession: StreamingTranscriptionSession, @unchecked Sendable {
    let providerName = "OpenAI live"

    private let queue = DispatchQueue(label: "com.uttr.realtime-transcription")
    private let task: URLSessionWebSocketTask?
    private let logger = Logger(subsystem: "com.uttr.app", category: "transcription")
    private let openedAt = Date()
    private let onWords: (@Sendable (String) -> Void)?

    private var configured = false
    private var pending: [String] = []
    private var commitRequested = false
    private var result: Result<String, StreamingTranscriptionError>?
    private var continuation: CheckedContinuation<String, Error>?

    init(
        apiKey: String, model: String = RealtimeTranscriptionProtocol.model, session: URLSession = .shared,
        onWords: (@Sendable (String) -> Void)? = nil
    ) {
        self.onWords = onWords
        guard let url = URL(string: RealtimeTranscriptionProtocol.endpoint) else {
            task = nil
            result = .failure(.connection("invalid endpoint"))
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(
            "Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
            forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        send(RealtimeTranscriptionProtocol.sessionUpdate(model: model))
        receiveNext()
    }

    func append(_ samples: [Float]) {
        queue.async { [self] in
            guard result == nil, !commitRequested else { return }
            let message = RealtimeTranscriptionProtocol.append(samples)
            if configured {
                send(message)
            } else {
                pending.append(message)
            }
        }
    }

    func finish(timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            queue.async { [self] in
                if let result {
                    continuation.resume(with: result.mapError { $0 as Error })
                    return
                }
                self.continuation = continuation
                commitRequested = true
                if configured {
                    send(RealtimeTranscriptionProtocol.commit)
                }
                queue.asyncAfter(deadline: .now() + timeout) { [self] in
                    resolve(.failure(.timedOut))
                }
            }
        }
    }

    func cancel() {
        queue.async { [self] in resolve(.failure(.cancelled)) }
    }

    // MARK: - Private (on `queue`)

    private func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            guard let self, let error else { return }
            queue.async { self.resolve(.failure(.connection(error.localizedDescription))) }
        }
    }

    private func receiveNext() {
        task?.receive { [weak self] message in
            guard let self else { return }
            queue.async {
                switch message {
                case .success(.string(let text)):
                    self.handle(RealtimeTranscriptionProtocol.parse(text))
                case .success:
                    break
                case .failure(let error):
                    self.resolve(.failure(.connection(error.localizedDescription)))
                    return
                }
                if self.result == nil { self.receiveNext() }
            }
        }
    }

    private func handle(_ event: RealtimeTranscriptionProtocol.ServerEvent) {
        switch event {
        case .sessionUpdated:
            configured = true
            let ms = Int(Date().timeIntervalSince(openedAt) * 1000)
            logger.info("Live transcription session ready in \(ms, privacy: .public) ms")
            pending.forEach(send)
            pending = []
            if commitRequested { send(RealtimeTranscriptionProtocol.commit) }
        case .completed(let transcript):
            resolve(.success(transcript))
        case .failed(let message):
            resolve(.failure(.server(message)))
        case .delta(let words):
            onWords?(words)
        case .other:
            break
        }
    }

    private func resolve(_ outcome: Result<String, StreamingTranscriptionError>) {
        guard result == nil else { return }
        result = outcome
        pending = []
        continuation?.resume(with: outcome.mapError { $0 as Error })
        continuation = nil
        task?.cancel(with: .normalClosure, reason: nil)
    }
}
