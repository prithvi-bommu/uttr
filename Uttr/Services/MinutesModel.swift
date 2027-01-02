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

    /// The failures only the user can put right, so worth an alert. The rest
    /// show as a line in the menu.
    enum AlertCause: String {
        case minutes, signIn

        init?(_ error: MinutesError) {
            switch error {
            case .noMinutes, .notEnoughForRecording: self = .minutes
            case .signedOut, .unauthorized: self = .signIn
            default: return nil
            }
        }
    }

    private static let alertedKey = "com.uttr.minutesAlerted"

    let account: any AccountService
    let packs: [MinutePack]
    private(set) var isStartingTrial = false

    /// Kept with the account they are about.
    private var switchOfferKey: String?
    private var trialError: (accountKey: String, message: String)?
    private var startedTrial: (accountKey: String, seconds: Int)?

    private var statuses: [String: MinutesStatus] = [:]
    private var reachable: Set<String> = []
    private var problem: Problem?

    @ObservationIgnored var configStore: ConfigurationStore?
    @ObservationIgnored var hasPremiumAccess: () -> Bool = { false }
    @ObservationIgnored var onSelectionChanged: () -> Void = {}
    /// A fresh paid balance of the signed-in account.
    @ObservationIgnored var onPaidBalance: (_ accountID: String, _ paidSeconds: Int) -> Void = { _, _ in }
    /// Tells the user why minutes were not used.
    @ObservationIgnored var announce: (Problem) -> Void = { _ in }

    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private let headers: [String: String]
    @ObservationIgnored private let tokens: any AccessTokenProviding
    @ObservationIgnored let http: any HTTPRequesting
    @ObservationIgnored private var latestRequest: [String: Int] = [:]
    /// Causes already alerted about and not yet put right, with the usable
    /// seconds then. Kept across launches.
    @ObservationIgnored private var alerted: [String: Int]
    @ObservationIgnored private let memory: UserDefaults?
    @ObservationIgnored private var wasSignedOut = false
    @ObservationIgnored private var unannounced: Problem?

    init(
        account: any AccountService,
        tokens: any AccessTokenProviding,
        packs: [MinutePack],
        baseURL: URL,
        headers: [String: String] = [:],
        http: any HTTPRequesting,
        memory: UserDefaults? = nil
    ) {
        self.memory = memory
        self.alerted = memory?.string(forKey: Self.alertedKey)
            .flatMap { try? JSONDecoder().decode([String: Int].self, from: Data($0.utf8)) } ?? [:]
        self.wasSignedOut = account.state == .signedOut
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

    /// Kept up to date by `PendingPacks`: when the checkout was opened, for
    /// accounts that came back from it and have seen no minutes.
    var waitingPacks: [String: Date] = [:]
    var returnedCheckouts: Set<String> = []
    var onDismissPackNote: (String) -> Void = { _ in }

    var waitingPackSince: Date? {
        account.state == .restoring ? nil : waitingPacks[accountKey]
    }

    var hasReturnedFromCheckout: Bool { returnedCheckouts.contains(accountKey) }

    func dismissPackNote() {
        onDismissPackNote(accountKey)
    }

    /// What the trial just started on this account came with.
    var startedTrialSeconds: Int? {
        startedTrial?.accountKey == accountKey ? startedTrial?.seconds : nil
    }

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
        if seconds > 0, seconds < 60 { return "\(seconds) second\(seconds == 1 ? "" : "s")" }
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
            guard accountID == id else { return nil }
            // A newer request is out: this caller gets its answer, unsaved.
            guard latestRequest[key] == request else { return status }
            statuses[key] = status
            reachable.insert(key)
            if let id {
                noteUsable(status.usableSeconds(), for: key)
                onPaidBalance(id, status.paidSeconds)
            }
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

    /// Asks now and then a few times a day, sooner after a failure, until
    /// cancelled.
    func keepFresh(pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async {
        while !Task.isCancelled {
            let answered = await refresh() != nil
            guard (try? await pause(answered ? .seconds(6 * 3600) : .seconds(300))) != nil else { return }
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
            startedTrial = (id, status.trialSeconds)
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
        forget(Self.mark(.minutes, accountKey))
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
            cleanup: configStore?.settings.cloudTranscription.minutesCleanup ?? false,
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
            // The answer carries the new balance: ask only if the rest is unknown.
            if let id, reachable.contains(key), var status = statuses[key] {
                // A balance asked for before this one is now out of date.
                latestRequest[key, default: 0] += 1
                status.paidSeconds = balance.paidSeconds
                status.trialSeconds = balance.trialSeconds
                if status.trialState == .active, balance.trialSeconds == 0 { status.trialState = .usedUp }
                statuses[key] = status
                noteUsable(status.usableSeconds(), for: key)
                onPaidBalance(id, status.paidSeconds)
                return
            }
        case .failed(let error, let charged):
            let failure = Problem(error: error, charged: charged, accountKey: key)
            problem = failure
            if let cause = AlertCause(error), alerted[Self.mark(cause, key)] == nil {
                alerted[Self.mark(cause, key)] = statuses[key]?.usableSeconds() ?? Int.max
                remember()
                unannounced = failure
            } else {
                unannounced = nil
            }
        }
        Task { await refresh() }
    }

    /// Signing in again puts a sign-in problem right.
    func accountChanged() {
        switch account.state {
        case .signedOut, .signingIn:
            wasSignedOut = true
        case .signedIn:
            guard wasSignedOut else { return }
            wasSignedOut = false
            alerted.keys.filter { $0.hasPrefix(AlertCause.signIn.rawValue) }.forEach(forget)
        case .restoring:
            break
        }
    }

    /// One sign-in mark for everyone: a signed-out dictation has no account.
    private static func mark(_ cause: AlertCause, _ accountKey: String) -> String {
        cause == .signIn ? cause.rawValue : "\(cause.rawValue):\(accountKey)"
    }

    /// More to use than at the alert means minutes were added.
    private func noteUsable(_ seconds: Int, for key: String) {
        let mark = Self.mark(.minutes, key)
        guard let then = alerted[mark] else { return }
        if seconds > then, then != Int.max {
            forget(mark)
        } else {
            alerted[mark] = min(then, seconds)
            remember()
        }
    }

    private func forget(_ mark: String) {
        alerted[mark] = nil
        remember()
    }

    private func remember() {
        let encoded = (try? JSONEncoder().encode(alerted)).flatMap { String(data: $0, encoding: .utf8) }
        memory?.set(encoded, forKey: Self.alertedKey)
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
                do {
                    return try await tokens.accessToken(for: id)
                } catch is AccessTokenError {
                    throw MinutesError.signedOut
                }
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
