import Foundation
import OSLog

enum CloudTranscriptionError: LocalizedError, Equatable {
    case requestFailed(status: Int)
    case invalidResponse
    case invalidModel

    var errorDescription: String? {
        switch self {
        case .requestFailed(let status):
            "Cloud transcription request failed (HTTP \(status))."
        case .invalidResponse:
            "The cloud transcription provider returned an invalid response."
        case .invalidModel:
            "The cloud transcription model name is not valid."
        }
    }
}

/// Builds the configured cloud transcriber, or nil when the active provider
/// has no key or model. The caller (AppEnvironment) also checks Uttr Pro.
enum CloudTranscriberFactory {
    static func make(config: CloudTranscriptionConfig) -> CloudSpeechTranscribing? {
        let provider = config.activeProviderConfig
        guard
            !provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !provider.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }

        let timeout = TimeInterval(config.timeoutSeconds)
        switch config.provider {
        case .openAI:
            return OpenAICloudTranscriber(config: provider, timeout: timeout)
        case .gemini:
            return GeminiCloudTranscriber(config: provider, timeout: timeout)
        case .meta:
            return MetaMuseTranscriber(config: provider, timeout: timeout)
        }
    }
}

/// Splits long recordings so every cloud provider accepts them: Gemini caps
/// inline requests at 20 MB (base64 adds a third), Meta at 10 minutes.
/// Clips up to `maxChunkDuration` go out as one request; longer ones are cut
/// at the quietest 100 ms frame near each boundary (a pause between words),
/// transcribed concurrently, and joined in order.
enum CloudAudioChunker {
    static let maxChunkDuration: TimeInterval = 300
    /// How far back from a chunk boundary to look for a pause.
    static let searchWindow: TimeInterval = 10
    static let frameDuration: TimeInterval = 0.1

    static func split(
        _ audio: CapturedAudio,
        maxChunkDuration: TimeInterval = maxChunkDuration,
        searchWindow: TimeInterval = searchWindow
    ) -> [CapturedAudio] {
        let rate = audio.sampleRate
        let maxSamples = Int(maxChunkDuration * rate)
        guard rate > 0, maxSamples > 0, audio.samples.count > maxSamples else { return [audio] }

        let frame = max(1, Int(frameDuration * rate))
        let window = min(Int(searchWindow * rate), maxSamples / 2)
        var chunks: [CapturedAudio] = []
        var start = 0
        while audio.samples.count - start > maxSamples {
            let hardEnd = start + maxSamples
            var cut = hardEnd
            var quietest = Float.greatestFiniteMagnitude
            var frameStart = hardEnd - frame
            while frameStart >= hardEnd - window {
                let rms = AudioPolicy.rootMeanSquare(Array(audio.samples[frameStart..<frameStart + frame]))
                if rms < quietest {
                    quietest = rms
                    cut = frameStart + frame / 2
                }
                frameStart -= frame
            }
            chunks.append(CapturedAudio(samples: Array(audio.samples[start..<cut]), sampleRate: rate))
            start = cut
        }
        chunks.append(CapturedAudio(samples: Array(audio.samples[start...]), sampleRate: rate))
        return chunks
    }

    /// Transcribes `audio` with `transcriber`, chunking when needed. Any chunk
    /// failing fails the whole call so the caller can fall back as a unit.
    static func transcribe(_ audio: CapturedAudio, using transcriber: CloudSpeechTranscribing) async throws -> String {
        let chunks = split(audio)
        guard chunks.count > 1 else { return try await transcriber.transcribe(audio) }

        return try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, chunk) in chunks.enumerated() {
                group.addTask { (index, try await transcriber.transcribe(chunk)) }
            }
            var texts = [String](repeating: "", count: chunks.count)
            for try await (index, text) in group {
                texts[index] = text
            }
            return texts.filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

/// Encodes captured Float32 samples as a 16-bit PCM mono WAV file in memory.
/// Audio is never written to disk.
enum WAVEncoder {
    static func encode(_ audio: CapturedAudio) -> Data {
        let sampleRate = UInt32(audio.sampleRate.rounded())
        let bitsPerSample: UInt16 = 16
        let channels: UInt16 = 1
        let blockAlign = channels * bitsPerSample / 8
        let byteRate = sampleRate * UInt32(blockAlign)
        let dataSize = UInt32(audio.samples.count) * UInt32(blockAlign)

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: Array("RIFF".utf8))
        data.appendLittleEndian(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.appendLittleEndian(UInt32(16))          // PCM fmt chunk size
        data.appendLittleEndian(UInt16(1))           // PCM format
        data.appendLittleEndian(channels)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitsPerSample)
        data.append(contentsOf: Array("data".utf8))
        data.appendLittleEndian(dataSize)

        var pcm = [Int16]()
        pcm.reserveCapacity(audio.samples.count)
        for sample in audio.samples {
            let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
            pcm.append(Int16(clamped * Float(Int16.max)))
        }
        pcm.withUnsafeBufferPointer { buffer in
            for value in buffer {
                data.appendLittleEndian(UInt16(bitPattern: value))
            }
        }
        return data
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

/// OpenAI speech-to-text: `POST /v1/audio/transcriptions` (multipart).
struct OpenAICloudTranscriber: CloudSpeechTranscribing {
    let config: ProviderConfig
    let timeout: TimeInterval
    var http: HTTPRequesting = URLSessionHTTPRequester()
    var boundary = "uttr-\(UUID().uuidString)"

    var providerName: String { "OpenAI" }
    var warmUpURL: URL? { URL(string: "https://api.openai.com/") }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        let (data, status) = try await http.send(makeRequest(audio))
        guard (200...299).contains(status) else {
            throw CloudTranscriptionError.requestFailed(status: status)
        }
        return try Self.extractText(from: data)
    }

    func makeRequest(_ audio: CapturedAudio) throws -> URLRequest {
        guard let url = URL(string: "https://api.openai.com/v1/audio/transcriptions") else {
            throw CloudTranscriptionError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(
            "Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
            forHTTPHeaderField: "Authorization")
        var body = MultipartBody(boundary: boundary)
        body.addPart(name: "model", body: Data(config.model.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        body.addPart(name: "response_format", body: Data("json".utf8))
        body.addPart(name: "file", filename: "dictation.wav", contentType: "audio/wav", body: WAVEncoder.encode(audio))
        request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body.finalized()
        return request
    }

    /// `{"text": "..."}`. An empty string is a valid "heard nothing" result.
    static func extractText(from data: Data) throws -> String {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let text = json["text"] as? String
        else { throw CloudTranscriptionError.invalidResponse }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Shared multipart/form-data body builder.
struct MultipartBody {
    let boundary: String
    private(set) var data = Data()

    init(boundary: String) {
        self.boundary = boundary
    }

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func addPart(name: String, filename: String? = nil, contentType: String? = nil, body: Data) {
        var disposition = "Content-Disposition: form-data; name=\"\(name)\""
        if let filename { disposition += "; filename=\"\(filename)\"" }
        data.append(Data("--\(boundary)\r\n\(disposition)\r\n".utf8))
        if let contentType { data.append(Data("Content-Type: \(contentType)\r\n".utf8)) }
        data.append(Data("\r\n".utf8))
        data.append(body)
        data.append(Data("\r\n".utf8))
    }

    func finalized() -> Data {
        data + Data("--\(boundary)--\r\n".utf8)
    }
}

/// Meta Model API, Muse Voice Transcribe: `POST /v1/asr/transcribe` with a
/// JSON `request` part and a WAV `audio` part (16 kHz mono PCM is accepted).
struct MetaMuseTranscriber: CloudSpeechTranscribing {
    let config: ProviderConfig
    let timeout: TimeInterval
    var http: HTTPRequesting = URLSessionHTTPRequester()
    var boundary = "uttr-\(UUID().uuidString)"

    var providerName: String { "Meta Muse" }
    var warmUpURL: URL? { URL(string: "https://api.meta.ai/") }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        let (data, status) = try await http.send(makeRequest(audio))
        guard (200...299).contains(status) else {
            throw CloudTranscriptionError.requestFailed(status: status)
        }
        return try Self.extractText(from: data)
    }

    func makeRequest(_ audio: CapturedAudio) throws -> URLRequest {
        guard let url = URL(string: "https://api.meta.ai/v1/asr/transcribe") else {
            throw CloudTranscriptionError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(
            "Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
            forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var body = MultipartBody(boundary: boundary)
        let options = try JSONSerialization.data(withJSONObject: [
            "model": config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "audioEncoding": "WAV",
            "mode": "PUSH_TO_TALK",
        ])
        body.addPart(name: "request", contentType: "application/json", body: options)
        body.addPart(name: "audio", filename: "dictation.wav", contentType: "audio/wav", body: WAVEncoder.encode(audio))
        request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body.finalized()
        return request
    }

    /// `{"transcript": "...", ...}`.
    static func extractText(from data: Data) throws -> String {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let text = json["transcript"] as? String
        else { throw CloudTranscriptionError.invalidResponse }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Gemini speech-to-text: inline WAV audio + an instruction to
/// `generateContent`.
struct GeminiCloudTranscriber: CloudSpeechTranscribing {
    let config: ProviderConfig
    let timeout: TimeInterval
    var http: HTTPRequesting = URLSessionHTTPRequester()

    var providerName: String { "Gemini" }
    var warmUpURL: URL? { URL(string: "https://generativelanguage.googleapis.com/") }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        let (data, status) = try await http.send(makeRequest(audio))
        guard (200...299).contains(status) else {
            throw CloudTranscriptionError.requestFailed(status: status)
        }
        guard let text = GeminiAPI.extractText(from: data) else {
            throw CloudTranscriptionError.invalidResponse
        }
        return text
    }

    func makeRequest(_ audio: CapturedAudio) throws -> URLRequest {
        do {
            return try GeminiAPI.generateContentRequest(
                model: config.model,
                apiKey: config.apiKey,
                body: [
                    "contents": [[
                        "role": "user",
                        "parts": [
                            ["text": Self.instruction],
                            ["inline_data": [
                                "mime_type": "audio/wav",
                                "data": WAVEncoder.encode(audio).base64EncodedString(),
                            ]],
                        ],
                    ]],
                ],
                timeout: timeout)
        } catch GeminiAPI.RequestError.invalidModel {
            throw CloudTranscriptionError.invalidModel
        }
    }

    static let instruction = """
    Transcribe this dictation exactly as spoken, with natural punctuation and \
    capitalization. Return only the transcript text: no quotes, labels, \
    timestamps or commentary. If there is no speech, return an empty response.
    """
}
