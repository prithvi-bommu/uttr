import Foundation

/// Packs paid for in the browser that have not shown up yet. Payment providers
/// often take longer than anyone waits on a return link, so each is remembered
/// until the balance rises or it expires, whichever refresh sees that first.
@MainActor
final class PendingPacks {
    struct Record: Codable, Equatable {
        /// The paid balance to beat. Follows it down while the user dictates.
        var paidSeconds: Int
        /// Seconds bought and not yet seen, one entry per pack. Empty once all
        /// have arrived.
        var expected: [Int]
        var hadAccess: Bool
        var started: Date
        /// False once a later checkout was for something else, so that its
        /// return link is not taken to be about this.
        var awaitsReturn: Bool
        /// A pack arrived while others stayed due. Absent in older records.
        var anotherArrived: Bool?

        var isWaiting: Bool { !expected.isEmpty }
    }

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
        publish()
    }

    /// So that the balance can name what has not arrived.
    private func publish() {
        minutes.duePacks = records.compactMapValues { record in
            record.expected.last.map {
                .init(seconds: $0, since: record.started, anotherArrived: record.anotherArrived == true)
            }
        }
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

    func checkoutOpened(
        for pack: MinutePack, accountID: String, paidSeconds: Int, hadAccess: Bool
    ) {
        var all = records.mapValues { record in
            var record = record
            record.awaitsReturn = false
            return record
        }
        var record = all[accountID].flatMap { $0.isWaiting ? $0 : nil }
            ?? Record(
                paidSeconds: paidSeconds, expected: [], hadAccess: hadAccess,
                started: now(), awaitsReturn: true)
        // An earlier pack still on its way keeps its balance to beat.
        record.paidSeconds = min(record.paidSeconds, paidSeconds)
        record.expected.append(pack.minutes * 60)
        record.started = now()
        record.awaitsReturn = true
        record.anotherArrived = nil
        all[accountID] = record
        records = all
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
    /// what completes a pack, once.
    func balanceSeen(accountID: String, paidSeconds: Int) {
        guard var record = records[accountID], record.isWaiting else { return }
        guard paidSeconds > record.paidSeconds else {
            record.paidSeconds = paidSeconds
            records[accountID] = record
            return
        }
        if paidSeconds - record.paidSeconds >= record.expected.reduce(0, +) {
            record.expected = []
        } else {
            record.expected.removeFirst()
            record.anotherArrived = true
        }
        record.paidSeconds = paidSeconds
        records[accountID] = record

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

    /// Asks quietly, with growing gaps, while a pack of this account is due.
    func checkInBackground(for accountID: String, immediately: Bool = false) {
        guard records[accountID]?.isWaiting == true else { return }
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
        minutes.account.state.account?.id == accountID && records[accountID]?.isWaiting == true
    }
}
