import Foundation

// The client for prepaid minutes (`docs/PREPAID_MINUTES.md`). Shared with the
// iPhone, so no AppKit and no sign-in library: the access token comes from a
// closure.

/// Why a minutes request did not work. One case for each code in the server's
/// contract, plus what can go wrong on the way there.
enum MinutesError: Error, Hashable, Sendable {
    case badRequest
    case invalidAudio
    case unauthorized
    case noMinutes
    case notAllowed
    case notFound
    case methodNotAllowed
    case uploadTimeout
    case duplicateRequest
    case trialUsed
    case tooLong
    case accountLimit
    case transcriptionFailed
    case serviceLimit
    case unavailable
    /// Nobody is signed in, or no token could be had for the account.
    case signedOut
    case offline
    case timedOut
    /// A recording sent in pieces needs more than is left. Nothing was sent.
    case notEnoughForRecording
    /// An answer this build does not understand.
    case unexpected(status: Int)

    private static let codes: [String: MinutesError] = [
        "bad_request": .badRequest, "invalid_audio": .invalidAudio, "unauthorized": .unauthorized,
        "no_minutes": .noMinutes, "not_allowed": .notAllowed, "not_found": .notFound,
        "method_not_allowed": .methodNotAllowed, "upload_timeout": .uploadTimeout,
        "duplicate_request": .duplicateRequest, "trial_used": .trialUsed, "too_long": .tooLong,
        "account_limit": .accountLimit, "transcription_failed": .transcriptionFailed,
        "service_limit": .serviceLimit, "unavailable": .unavailable,
    ]

    init(code: String?, status: Int) {
        if let known = code.flatMap({ Self.codes[$0] }) {
            self = known
            return
        }
        // The platform answers without our codes, such as before deployment.
        self = switch status {
        case 401: .unauthorized
        case 404: .notFound
        case 500...: .unavailable
        default: .unexpected(status: status)
        }
    }
}

enum MinutesTrialState: String, Equatable, Sendable {
    case notStarted = "not_started"
    case active
    case usedUp = "used_up"
    case expired
}

struct MinutesTrialOffer: Equatable, Sendable, Decodable {
    let seconds: Int
    let hours: Int
}

struct MinutesBalance: Equatable, Sendable, Decodable {
    let paidSeconds: Int
    let trialSeconds: Int

    enum CodingKeys: String, CodingKey {
        case paidSeconds = "paid_seconds"
        case trialSeconds = "trial_seconds"
    }
}

/// `GET /minutes`. Signed out, only `available` is sent.
struct MinutesStatus: Equatable, Sendable, Decodable {
    var available: Bool
    var paidSeconds: Int
    var trialSeconds: Int
    var trialState: MinutesTrialState?
    var trialExpiresAt: Date?
    var trialOffer: MinutesTrialOffer?
    var maxRequestSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case available
        case paidSeconds = "paid_seconds"
        case trialSeconds = "trial_seconds"
        case trialState = "trial_state"
        case trialExpiresAt = "trial_expires_at"
        case trialOffer = "trial_offer"
        case maxRequestSeconds = "max_request_seconds"
    }

    init(
        available: Bool, paidSeconds: Int = 0, trialSeconds: Int = 0,
        trialState: MinutesTrialState? = nil, trialExpiresAt: Date? = nil,
        trialOffer: MinutesTrialOffer? = nil, maxRequestSeconds: Int? = nil
    ) {
        self.available = available
        self.paidSeconds = paidSeconds
        self.trialSeconds = trialSeconds
        self.trialState = trialState
        self.trialExpiresAt = trialExpiresAt
        self.trialOffer = trialOffer
        self.maxRequestSeconds = maxRequestSeconds
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        available = try values.decode(Bool.self, forKey: .available)
        paidSeconds = try values.decodeIfPresent(Int.self, forKey: .paidSeconds) ?? 0
        trialSeconds = try values.decodeIfPresent(Int.self, forKey: .trialSeconds) ?? 0
        trialState = try values.decodeIfPresent(String.self, forKey: .trialState)
            .flatMap(MinutesTrialState.init(rawValue:))
        trialExpiresAt = try values.decodeIfPresent(String.self, forKey: .trialExpiresAt)
            .flatMap(Self.date)
        trialOffer = try values.decodeIfPresent(MinutesTrialOffer.self, forKey: .trialOffer)
        maxRequestSeconds = try values.decodeIfPresent(Int.self, forKey: .maxRequestSeconds)
    }

    /// The database writes microseconds, and leaves them off a whole second.
    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
    }

    /// Trial time still usable at `now`: a saved answer can outlive the trial.
    func usableTrialSeconds(at now: Date = Date()) -> Int {
        guard let trialExpiresAt, trialExpiresAt > now else { return 0 }
        return trialSeconds
    }

    func usableSeconds(at now: Date = Date()) -> Int {
        paidSeconds + usableTrialSeconds(at: now)
    }
}

struct MinutesTranscript: Equatable, Sendable, Decodable {
    let text: String
    let secondsCharged: Int
    let balance: MinutesBalance

    enum CodingKeys: String, CodingKey {
        case text
        case secondsCharged = "seconds_charged"
        case balance
    }
}

/// One account's view of the server, or a signed-out one.
struct MinutesClient: Sendable {
    /// `nil` when signed out. Throws when the account this client was made for
    /// is no longer the one signed in.
    typealias AccessToken = @Sendable () async throws -> String?

    let baseURL: URL
    /// Sent with every request, such as the project's publishable key.
    var headers: [String: String] = [:]
    let accessToken: AccessToken
    var http: any HTTPRequesting = URLSessionHTTPRequester()

    func status() async throws -> MinutesStatus {
        try await send("", method: "GET", timeout: 10, signInRequired: false)
    }

    func startTrial() async throws -> MinutesStatus {
        try await send("trial", method: "POST", timeout: 15)
    }

    /// `wav` as `WAVEncoder` writes it. Every call is a new request: the server
    /// never accepts an ID twice.
    func transcribe(
        wav: Data, cleanup: Bool, timeout: TimeInterval, requestID: UUID = UUID()
    ) async throws -> MinutesTranscript {
        try await send(
            "transcribe", method: "POST", timeout: timeout, body: wav,
            extra: [
                "content-type": "audio/wav",
                "x-uttr-request-id": requestID.uuidString.lowercased(),
                "x-uttr-cleanup": cleanup ? "on" : "off",
            ])
    }

    private func send<Answer: Decodable & Sendable>(
        _ path: String, method: String, timeout: TimeInterval,
        body: Data? = nil, extra: [String: String] = [:], signInRequired: Bool = true
    ) async throws -> Answer {
        let token: String?
        do {
            token = try await accessToken()
        } catch is URLError {
            throw MinutesError.offline
        } catch {
            throw MinutesError.signedOut
        }
        if token == nil, signInRequired { throw MinutesError.signedOut }

        var request = URLRequest(
            url: path.isEmpty ? baseURL : baseURL.appending(path: path), timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers.merging(extra, uniquingKeysWith: { $1 }) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, status) = try await Self.withDeadline(timeout) { [http, request] in
            try await http.send(request)
        }
        guard status == 200 else {
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw MinutesError(code: code, status: status)
        }
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw MinutesError.unexpected(status: status)
        }
    }

    /// `URLRequest`'s own timeout restarts whenever bytes move, so this bounds
    /// the whole request.
    private static func withDeadline(
        _ seconds: TimeInterval, _ work: @escaping @Sendable () async throws -> (Data, Int)
    ) async throws -> (Data, Int) {
        do {
            return try await withThrowingTaskGroup(of: (Data, Int).self) { group in
                group.addTask(operation: work)
                group.addTask {
                    try await Task.sleep(for: .seconds(seconds))
                    throw MinutesError.timedOut
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw MinutesError.timedOut }
                return first
            }
        } catch let error as MinutesError {
            throw error
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .timedOut ? MinutesError.timedOut : MinutesError.offline
        }
    }
}
