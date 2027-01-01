import Foundation
import Observation

/// Prepaid minutes on this Mac: what the server says about the signed-in
/// account, and what the app does with it. Answers are kept per account, so one
/// account's minutes are never shown under another.
@MainActor @Observable
final class MinutesModel {
    struct Problem: Equatable {
        let error: MinutesError
        /// Earlier pieces of that recording were counted.
        let charged: Bool
        fileprivate let accountKey: String
    }

    private struct Announced: Hashable {
        let accountKey: String
        let error: MinutesError
    }

    let account: any AccountService
    let packs: [MinutePack]
    private(set) var isStartingTrial = false

    /// Kept with the account they are about.
    private var switchOfferKey: String?
    private var trialError: (accountKey: String, message: String)?

    private var statuses: [String: MinutesStatus] = [:]
    private var reachable: Set<String> = []
    private var problem: Problem?

    @ObservationIgnored var configStore: ConfigurationStore?
    @ObservationIgnored var hasPremiumAccess: () -> Bool = { false }
    @ObservationIgnored var onSelectionChanged: () -> Void = {}
    /// Tells the user why minutes were not used.
    @ObservationIgnored var announce: (Problem) -> Void = { _ in }

    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private let headers: [String: String]
    @ObservationIgnored private let tokens: any AccessTokenProviding
    @ObservationIgnored let http: any HTTPRequesting
    @ObservationIgnored private var latestRequest: [String: Int] = [:]
    @ObservationIgnored private var announced: Set<Announced> = []
    @ObservationIgnored private var unannounced: Problem?

    init(
        account: any AccountService,
        tokens: any AccessTokenProviding,
        packs: [MinutePack],
        baseURL: URL,
        headers: [String: String] = [:],
        http: any HTTPRequesting
    ) {
        self.account = account
        self.tokens = tokens
        self.packs = packs
        self.baseURL = baseURL
        self.headers = headers
        self.http = http
    }

    /// Reaches no server. The default, so that nothing contacts one by accident.
    static func offline(account: any AccountService, packs: [MinutePack] = []) -> MinutesModel {
        MinutesModel(
            account: account, tokens: NoAccessTokens(), packs: packs,
            baseURL: URL(fileURLWithPath: "/"), http: OfflineHTTP())
    }

    // MARK: - What to show

    /// Minutes arrived, but the user's own key still does the dictating.
    var offersSwitch: Bool { switchOfferKey == accountKey }

    /// A message from the last trial attempt.
    var errorMessage: String? {
        trialError?.accountKey == accountKey ? trialError?.message : nil
    }

    private var accountID: String? { account.state.account?.id }
    private var accountKey: String { accountID ?? "" }

    var status: MinutesStatus? {
        account.state == .restoring ? nil : statuses[accountKey]
    }

    /// The server answered just now and said yes. Otherwise nothing is offered.
    var isOffered: Bool {
        status?.available == true && reachable.contains(accountKey)
    }

    /// Chosen to dictate with.
    var isSelected: Bool {
        guard let settings = configStore?.settings else { return false }
        return settings.transcriptionEngine == .cloud && settings.cloudTranscription.source == .minutes
    }

    /// Anyone who chose minutes keeps seeing them, to be able to switch back.
    var isShown: Bool {
        isOffered || configStore?.settings.cloudTranscription.source == .minutes
    }

    var currentProblem: Problem? {
        isSelected && problem?.accountKey == accountKey ? problem : nil
    }

    /// For the confirmation before deleting the account.
    var deletionWarning: String? {
        guard accountID != nil, let seconds = status?.usableSeconds(), seconds > 0 else { return nil }
        return "You have \(Self.text(forSeconds: seconds)) of Uttr minutes left. They are lost, "
            + "and deleting the account does not refund them."
    }

    nonisolated static func text(forSeconds seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) second\(seconds == 1 ? "" : "s")" }
        let minutes = seconds / 60
        return "\(minutes.formatted()) minute\(minutes == 1 ? "" : "s")"
    }

    // MARK: - Server

    /// Asks the server again. `nil` when it could not be asked, or the account
    /// changed while asking.
    @discardableResult
    func refresh() async -> MinutesStatus? {
        guard account.state != .restoring else { return nil }
        let id = accountID
        let key = id ?? ""
        let request = (latestRequest[key] ?? 0) + 1
        latestRequest[key] = request
        do {
            let status = try await client(for: id).status()
            guard accountID == id, latestRequest[key] == request else { return nil }
            statuses[key] = status
            reachable.insert(key)
            return status
        } catch {
            guard latestRequest[key] == request else { return nil }
            reachable.remove(key)
            // Not deployed, or refused: forget. Offline keeps the last balance.
            if let error = error as? MinutesError, error == .notFound || error == .notAllowed {
                statuses[key] = nil
            }
            return nil
        }
    }

    func startTrial() async {
        guard let id = accountID, !isStartingTrial else { return }
        isStartingTrial = true
        defer { isStartingTrial = false }
        trialError = nil
        do {
            let status = try await client(for: id).startTrial()
            guard accountID == id else { return }
            statuses[id] = status
            reachable.insert(id)
            acquired()
        } catch {
            guard accountID == id else { return }
            trialError = (id, (error as? MinutesError) == .trialUsed
                ? "This account has already had its free trial."
                : "Couldn\u{2019}t start the trial. Check your connection and try again.")
            await refresh()
        }
    }

    // MARK: - Choosing what to dictate with

    /// After buying or starting a trial. Someone whose own key already works
    /// is asked rather than switched.
    func acquired() {
        problem = nil
        unannounced = nil
        announced = []
        guard let settings = configStore?.settings else { return }
        let ownKeyWorks = hasPremiumAccess()
            && CloudTranscriberFactory.make(config: settings.cloudTranscription) != nil
        if ownKeyWorks, !isSelected {
            switchOfferKey = accountKey
        } else {
            useMinutes()
        }
    }

    func useMinutes() {
        switchOfferKey = nil
        try? configStore?.update {
            $0.transcriptionEngine = .cloud
            $0.cloudTranscription.source = .minutes
        }
        onSelectionChanged()
    }

    // MARK: - Dictating

    /// For one dictation, bound to the account signed in now.
    func makeTranscriber() -> MinutesTranscriber {
        let id = accountID
        return MinutesTranscriber(
            client: client(for: id),
            cleanup: configStore?.settings.cloudTranscription.minutesCleanup ?? true,
            knownStatus: { [weak self] in await self?.knownStatus(for: id) },
            report: { [weak self] outcome in await self?.record(outcome, for: id) })
    }

    private func knownStatus(for id: String?) async -> MinutesStatus? {
        guard accountID == id else { return nil }
        if let status { return status }
        return await refresh()
    }

    private func record(_ outcome: MinutesTranscriber.Outcome, for id: String?) {
        // A late answer for an account that has since changed.
        guard accountID == id else { return }
        let key = id ?? ""
        switch outcome {
        case .transcribed(let balance):
            problem = nil
            unannounced = nil
            announced = []
            if var status = statuses[key] {
                status.paidSeconds = balance.paidSeconds
                status.trialSeconds = balance.trialSeconds
                if status.trialState == .active, balance.trialSeconds == 0 { status.trialState = .usedUp }
                statuses[key] = status
            }
        case .failed(let error, let charged):
            let failure = Problem(error: error, charged: charged, accountKey: key)
            problem = failure
            if announced.insert(Announced(accountKey: key, error: error)).inserted {
                unannounced = failure
            }
        }
        Task { await refresh() }
    }

    /// Called after the text has been pasted, so a message cannot get in the way.
    func announceIfNeeded() {
        guard let failure = unannounced, failure.accountKey == accountKey else { return }
        unannounced = nil
        announce(failure)
    }

    private func client(for id: String?) -> MinutesClient {
        let tokens = tokens
        return MinutesClient(
            baseURL: baseURL, headers: headers,
            accessToken: {
                guard let id else { return nil }
                return try await tokens.accessToken(for: id)
            },
            http: http)
    }
}

/// The stand-ins behind `MinutesModel.offline`.
struct OfflineHTTP: HTTPRequesting {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor
private final class NoAccessTokens: AccessTokenProviding {
    func accessToken(for accountID: String) async throws -> String {
        throw AccessTokenError.accountNotSignedIn
    }
}
