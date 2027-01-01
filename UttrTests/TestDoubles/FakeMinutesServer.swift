import Foundation
@testable import Uttr

/// Stands in for the minutes server. Nothing here reaches the network.
final class FakeMinutesServer: HTTPRequesting, @unchecked Sendable {
    struct Account {
        var paid = 0
        var trial = 0
        var trialState = "not_started"
    }

    private let lock = NSLock()
    private var state = State()

    private struct State {
        var requests: [URLRequest] = []
        var accounts: [String: Account] = [:]
        var available = true
        var failure: URLError?
        var statusFailure: (String, Int)?
        var transcribeFailures: [(String, Int)?] = []
        var hold: (@Sendable () async -> Void)?
    }

    private func access<T>(_ body: (inout State) -> T) -> T {
        lock.withLock { body(&state) }
    }

    var requests: [URLRequest] { access { $0.requests } }
    var uploads: [URLRequest] { requests.filter { $0.url?.lastPathComponent == "transcribe" } }
    var available: Bool {
        get { access { $0.available } }
        set { access { $0.available = newValue } }
    }
    /// Every request fails this way.
    var failure: URLError? {
        get { access { $0.failure } }
        set { access { $0.failure = newValue } }
    }
    var statusFailure: (String, Int)? {
        get { access { $0.statusFailure } }
        set { access { $0.statusFailure = newValue } }
    }
    /// One per upload in order; `nil` succeeds.
    var transcribeFailures: [(String, Int)?] {
        get { access { $0.transcribeFailures } }
        set { access { $0.transcribeFailures = newValue } }
    }
    /// Runs while a request is waiting for its answer.
    var hold: (@Sendable () async -> Void)? {
        get { access { $0.hold } }
        set { access { $0.hold = newValue } }
    }

    subscript(id: String) -> Account {
        get { access { $0.accounts[id] ?? Account() } }
        set { access { $0.accounts[id] = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        access { $0.requests.append(request) }
        // The answer is worked out when the request arrives, as a server would.
        let answer = try respond(to: request)
        await hold?()
        return answer
    }

    private func respond(to request: URLRequest) throws -> (Data, Int) {
        if let failure { throw failure }
        let token = request.value(forHTTPHeaderField: "Authorization")?
            .replacingOccurrences(of: "Bearer token-", with: "")
        let path = request.url?.lastPathComponent
        if path == "transcribe" {
            let failure = access { $0.transcribeFailures.isEmpty ? nil : $0.transcribeFailures.removeFirst() }
            if let failure { return error(failure) }
            guard let token else { return error(("unauthorized", 401)) }
            var account = self[token]
            let seconds = max(1, ((request.httpBody?.count ?? 44) - 44) / 32_000)
            account.paid = max(0, account.paid - seconds)
            self[token] = account
            return (Data("""
                {"text":"piece \(uploads.count)","seconds_charged":\(seconds),\
                "balance":{"paid_seconds":\(account.paid),"trial_seconds":\(account.trial)}}
                """.utf8), 200)
        }
        if let statusFailure { return error(statusFailure) }
        if path == "trial", let token {
            var account = self[token]
            guard account.trialState == "not_started" else { return error(("trial_used", 409)) }
            account.trial = 900
            account.trialState = "active"
            self[token] = account
        }
        guard let token else { return (Data(#"{"available":\#(available)}"#.utf8), 200) }
        let account = self[token]
        let offer = account.trialState == "not_started" ? #"{"seconds":900,"hours":24}"# : "null"
        let expires = account.trialState == "active" ? "\"2999-01-01T00:36:29.123456+00:00\"" : "null"
        return (Data("""
            {"available":\(available),"paid_seconds":\(account.paid),"trial_seconds":\(account.trial),\
            "trial_state":"\(account.trialState)","trial_expires_at":\(expires),"trial_offer":\(offer),\
            "live_enabled":false,"max_request_seconds":305}
            """.utf8), 200)
    }

    private func error(_ failure: (String, Int)) -> (Data, Int) {
        (Data(#"{"error":"\#(failure.0)"}"#.utf8), failure.1)
    }
}

/// A token names its account, so the fake server can tell who is asking.
@MainActor
final class FakeAccessTokens: AccessTokenProviding {
    private let account: any AccountService

    init(account: any AccountService) {
        self.account = account
    }

    func accessToken(for accountID: String) async throws -> String {
        guard account.state.account?.id == accountID else { throw AccessTokenError.accountNotSignedIn }
        return "token-\(accountID)"
    }
}
