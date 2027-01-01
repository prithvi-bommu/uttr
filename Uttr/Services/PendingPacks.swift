import Foundation

/// Pack checkouts whose minutes have not shown up. Payment providers often take
/// longer than anyone waits on a return link, so the balance is watched until
/// the checkout expires. Opening or returning from checkout proves no payment,
/// and one checkout may be tried many times, so no packs are counted: every
/// real rise of the balance is an arrival.
@MainActor
final class PendingPacks {
    struct Record: Codable, Equatable {
        /// The paid balance to beat. Follows it down while the user dictates.
        var paidSeconds: Int
        var hadAccess: Bool
        var started: Date
        /// False once a later checkout was for something else, so that its
        /// return link is not taken to be about this.
        var awaitsReturn: Bool
        // Absent in records of the version before, which counted packs.
        /// The browser came back from checkout.
        var returned: Bool?
        /// Minutes arrived since the last checkout.
        var arrived: Bool?
        /// The customer closed the note.
        var dismissed: Bool?

        var isWaiting: Bool { arrived != true }
        var showsNote: Bool { returned == true && isWaiting && dismissed != true }
    }

    /// Smaller rises are minutes held for a recording and given back. The
    /// smallest pack is 30,000 seconds.
    nonisolated static let smallestArrival = 900
    nonisolated static let lifetime: TimeInterval = 24 * 3600
    /// After this, past the background checks, a pack is no longer called on
    /// its way.
    nonisolated static let stillComingFor: TimeInterval = 10 * 60
    /// Between background checks: a few minutes in all.
    static let backgroundDelays: [Duration] = [.seconds(15), .seconds(30), .seconds(60), .seconds(120), .seconds(240)]
    private static let key = "com.uttr.pendingMinutesPurchase"

    /// Minutes arrived while nothing was waiting to report them.
    var onArrived: (RedemptionOutcome) -> Void = { _ in }

    private let defaults: UserDefaults
    private let minutes: MinutesModel
    private let pause: @MainActor (Duration) async -> Void
    private let now: () -> Date
    private var foregroundWaits = 0
    private var unclaimed: [String: RedemptionOutcome] = [:]
    private(set) var backgroundCheck: Task<Void, Never>?
    private var checkingAccount: String?

    init(
        defaults: UserDefaults, minutes: MinutesModel,
        pause: @escaping @MainActor (Duration) async -> Void, now: @escaping () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.minutes = minutes
        self.pause = pause
        self.now = now
        minutes.onDismissPackNote = { [weak self] in self?.dismissNote(for: $0) }
        publish()
    }

    /// What the screens need of the records.
    private func publish() {
        let current = records
        minutes.waitingPacks = current.filter { $0.value.showsNote }.mapValues(\.started)
        minutes.returnedCheckouts = Set(current.filter { $0.value.returned == true }.keys)
    }

    private var records: [String: Record] {
        get {
            guard let stored = defaults.string(forKey: Self.key),
                  let decoded = try? JSONDecoder().decode([String: Record].self, from: Data(stored.utf8))
            else { return [:] }
            return decoded.filter { now().timeIntervalSince($0.value.started) < Self.lifetime }
        }
        set {
            let encoded = (try? JSONEncoder().encode(newValue)).flatMap { String(data: $0, encoding: .utf8) }
            defaults.set(encoded, forKey: Self.key)
            publish()
        }
    }

    func record(for accountID: String) -> Record? { records[accountID] }

    /// A checkout link is out and someone may come back from it.
    var anyAwaitsReturn: Bool { records.values.contains(where: \.awaitsReturn) }

    func checkoutOpened(accountID: String, paidSeconds: Int, hadAccess: Bool) {
        var all = records.mapValues { record in
            var record = record
            record.awaitsReturn = false
            return record
        }
        // An earlier checkout still watched keeps its balance to beat.
        let earlier = all[accountID]?.paidSeconds ?? paidSeconds
        all[accountID] = Record(
            paidSeconds: min(earlier, paidSeconds), hadAccess: hadAccess,
            started: now(), awaitsReturn: true)
        records = all
    }

    /// The browser came back from the checkout last opened.
    func checkoutReturned() {
        records = records.mapValues { record in
            var record = record
            if record.awaitsReturn { record.returned = true }
            return record
        }
    }

    /// Hides the note. The balance is still watched.
    func dismissNote(for accountID: String) {
        records[accountID]?.dismissed = true
    }

    /// Another checkout started. Packs are kept: they may well have been paid.
    func otherCheckoutOpened() {
        records = records.mapValues { record in
            var record = record
            record.awaitsReturn = false
            return record
        }
    }

    /// Every fresh balance of the signed-in account comes through here, which is
    /// what reports an arrival, once.
    func balanceSeen(accountID: String, paidSeconds: Int) {
        guard var record = records[accountID] else { return }
        let rise = paidSeconds - record.paidSeconds
        record.paidSeconds = paidSeconds
        if rise >= Self.smallestArrival { record.arrived = true }
        records[accountID] = record
        guard rise >= Self.smallestArrival else { return }

        minutes.acquired()
        let outcome = RedemptionOutcome.minutesAdded(
            paidSeconds: paidSeconds, switched: !minutes.offersSwitch)
        if foregroundWaits > 0 {
            unclaimed[accountID] = outcome
        } else {
            onArrived(outcome)
        }
    }

    // MARK: - Waiting

    /// While someone is waiting to report an arrival themselves.
    func beginWaiting() {
        foregroundWaits += 1
    }

    /// Asks for the balance on behalf of a waiter. The answer counts even if a
    /// newer request has since gone out.
    func look(for accountID: String) async {
        guard let status = await minutes.refresh(),
              minutes.account.state.account?.id == accountID
        else { return }
        balanceSeen(accountID: accountID, paidSeconds: status.paidSeconds)
    }

    func claim(_ accountID: String) -> RedemptionOutcome? {
        unclaimed.removeValue(forKey: accountID)
    }

    func endWaiting() {
        foregroundWaits -= 1
        guard foregroundWaits == 0 else { return }
        let leftOver = unclaimed.values
        unclaimed = [:]
        leftOver.forEach(onArrived)
    }

    /// Asks quietly, with growing gaps, while a checkout of this account is
    /// watched.
    func checkInBackground(for accountID: String, immediately: Bool = false) {
        guard records[accountID] != nil else { return }
        // The account is synced often: that must not keep restarting a check.
        if immediately, checkingAccount == accountID { return }
        backgroundCheck?.cancel()
        checkingAccount = accountID
        let delays = (immediately ? [.zero] : []) + Self.backgroundDelays
        backgroundCheck = Task { [weak self] in
            defer { if !Task.isCancelled { self?.checkingAccount = nil } }
            for delay in delays {
                guard let pause = self?.pause else { return }
                await pause(delay)
                guard !Task.isCancelled, let self, isDue(accountID) else { return }
                await minutes.refresh()
                guard isDue(accountID) else { return }
            }
        }
    }

    private func isDue(_ accountID: String) -> Bool {
        minutes.account.state.account?.id == accountID && records[accountID] != nil
    }
}
