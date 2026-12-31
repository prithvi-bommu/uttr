import Foundation
import Testing
@testable import UttrMobile

@Suite("Recording files and upload")
struct RecordingTests {
    private let store = RecordingStore(
        folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func config(_ provider: CloudTranscriptionProvider) -> CloudTranscriptionConfig {
        var config = CloudTranscriptionConfig()
        config.provider = provider
        config.openAI.apiKey = "test-key"
        config.meta.apiKey = "test-key"
        return config
    }

    @Test("Offers the newest recording and deletes ones older than a day")
    func unfinished() throws {
        #expect(store.unfinished() == nil)
        let recording = try store.create()
        #expect(store.unfinished()?.url.lastPathComponent == recording.url.lastPathComponent)
        #expect(store.unfinished(now: Date() + RecordingStore.maximumAge + 60) == nil)
        #expect(!FileManager.default.fileExists(atPath: recording.url.path))
    }

    @Test("Uploads the whole recording as one valid WAV", arguments: [CloudTranscriptionProvider.openAI, .meta])
    func upload(provider: CloudTranscriptionProvider) async throws {
        let recording = try store.create()
        defer { recording.delete() }
        let pcm = Data((0..<600_000).map { UInt8($0 % 251) })
        // The odd last byte is a sample cut in half.
        try (pcm + [7]).write(to: recording.url)
        let text = try await RecordingUploader { request, file in
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            let body = try Data(contentsOf: file)
            let start = try #require(body.range(of: Data("RIFF".utf8), options: .backwards)?.lowerBound)
            let size = body[(start + 40)..<(start + 44)].reversed().reduce(0) { $0 << 8 | Int($1) }
            #expect(size == pcm.count)
            #expect(Data(body[(start + 44)..<(start + 44 + size)]) == pcm)
            #expect(body.suffix(4) == Data("--\r\n".utf8))
            return (Data(#"{"text":" hi ","transcript":" hi "}"#.utf8), 200)
        }.transcribe(recording.url, config: config(provider))
        #expect(text == "hi")
    }

    @Test("Pads a very short recording to one second")
    func padding() throws {
        let recording = try store.create()
        defer { recording.delete() }
        try Data(count: 4800).write(to: recording.url)
        let template = WAVEncoder.encode(CapturedAudio(samples: [], sampleRate: 24_000)) + Data("end".utf8)
        let file = recording.url.appendingPathExtension("body")
        defer { try? FileManager.default.removeItem(at: file) }
        try RecordingUploader.writeBody(template: template, recording: recording.url, to: file)
        #expect(try Data(contentsOf: file).count == 44 + 48_000 + 3)
    }

    @Test("Each failure gets its own message", arguments: [
        (401, DictationProblem.keyRejected(.meta)), (402, .billing(.meta)), (429, .limitReached(.meta)),
    ])
    func problems(status: Int, expected: DictationProblem) {
        let problem = DictationProblem.from(CloudTranscriptionError.requestFailed(status: status), provider: .meta)
        #expect(problem == expected)
        #expect(problem.hasRecording)
    }

    @Test("No connection and a timeout are told apart")
    func network() {
        #expect(DictationProblem.from(URLError(.notConnectedToInternet), provider: .openAI) == .offline)
        #expect(DictationProblem.from(URLError(.timedOut), provider: .openAI) == .timedOut(.openAI))
    }
}
