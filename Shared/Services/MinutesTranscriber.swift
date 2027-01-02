import Foundation

/// Cloud transcription paid for with prepaid minutes. Made for one dictation and
/// one account.
struct MinutesTranscriber: CloudSpeechTranscribing {
    /// What happened, for the balance and for telling the user why minutes were
    /// not used. Called once per dictation.
    enum Outcome: Equatable, Sendable {
        case transcribed(MinutesBalance)
        /// `charged` is true when earlier pieces of this recording were.
        case failed(MinutesError, charged: Bool)
    }

    let client: MinutesClient
    /// The account's last known status, fetched if there is none. Only needed
    /// for a recording too long to send in one piece.
    let knownStatus: @Sendable () async -> MinutesStatus?
    let report: @Sendable (Outcome) async -> Void
    /// One for the dictation. An upload after a failed live one repeats it, and
    /// the server takes each ID once, so nobody can be charged twice.
    private let requestID: UUID
    private let live: MinutesLiveUpload

    init(
        client: MinutesClient, knownStatus: @escaping @Sendable () async -> MinutesStatus?,
        report: @escaping @Sendable (Outcome) async -> Void
    ) {
        self.client = client
        self.knownStatus = knownStatus
        self.report = report
        requestID = UUID()
        live = client.liveUpload(requestID: requestID)
    }

    var providerName: String { "Uttr minutes" }
    var warmUpURL: URL? { client.baseURL }

    /// How long to wait for a piece this long. A healthy server answers in a few
    /// seconds; its own limits (30 s upload, 50 s transcription)
    /// add up to about 80 s, which only a long recording is worth waiting for.
    /// Giving up on a request the server later finishes still costs the minutes,
    /// so this is not cut finer.
    static func timeout(forSeconds seconds: TimeInterval) -> TimeInterval {
        min(110, 30 + seconds * 0.25)
    }

    func beginSending() -> LiveAudioSink? {
        live.start()
        return { [live] samples in live.append(samples) }
    }

    func cancelSending() { live.cancel() }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        try await transcribeRecording(audio)
    }

    /// Pieces go one after another, so that the first failure stops the rest.
    func transcribeRecording(_ audio: CapturedAudio) async throws -> String {
        var charged = false
        do {
            if let answer = try await live.finish(
                seconds: audio.duration, timeout: Self.timeout(forSeconds: audio.duration)) {
                await report(.transcribed(answer.balance))
                return answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            var chunks = CloudAudioChunker.split(audio)
            if chunks.count > 1 {
                guard let status = await knownStatus() else { throw MinutesError.unavailable }
                if let limit = status.maxRequestSeconds, TimeInterval(limit) < CloudAudioChunker.maxChunkDuration {
                    chunks = CloudAudioChunker.split(audio, maxChunkDuration: TimeInterval(limit))
                }
                // Nobody should pay for the start of a dictation they will not
                // get. The server rounds each piece up.
                let needed = chunks.reduce(0) { $0 + Int($1.duration.rounded(.up)) }
                guard status.usableSeconds() >= needed else { throw MinutesError.notEnoughForRecording }
            }

            var texts: [String] = []
            var balance: MinutesBalance?
            for chunk in chunks {
                try Task.checkCancellation()
                let answer = try await client.transcribe(
                    wav: WAVEncoder.encode(chunk),
                    timeout: Self.timeout(forSeconds: chunk.duration),
                    requestID: charged ? UUID() : requestID)
                charged = true
                texts.append(answer.text.trimmingCharacters(in: .whitespacesAndNewlines))
                balance = answer.balance
            }
            if let balance { await report(.transcribed(balance)) }
            return texts.filter { !$0.isEmpty }.joined(separator: " ")
        } catch let error as MinutesError {
            await report(.failed(error, charged: charged))
            throw error
        }
    }
}
