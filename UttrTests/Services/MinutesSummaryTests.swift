import Foundation
import Testing
@testable import Uttr

@Suite("What the balance says", .timeLimit(.minutes(1)))
@MainActor
struct MinutesSummaryTests {
    private let now = Date()

    private func until(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func summary(_ harness: MinutesHarness, at date: Date = Date()) throws -> MinutesSummary {
        MinutesSummary(
            status: try #require(harness.minutes.status), due: harness.minutes.duePack,
            startedTrialSeconds: harness.minutes.startedTrialSeconds, now: date)
    }

    private func signedIn(paid: Int = 0) async throws -> MinutesHarness {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: paid)
        try await harness.signIn()
        return harness
    }

    @Test("a trial on its own is counted, explained and confirmed until used")
    func trialOnly() async throws {
        let harness = try await signedIn()
        await harness.minutes.startTrial()
        let expires = try #require(harness.minutes.status?.trialExpiresAt)

        let said = try summary(harness)

        #expect(said.total == "15 minutes")
        #expect(said.breakdown == ["15 free minutes, until \(until(expires))", "0 bought"])
        #expect(said.trialReady == "Your 15 free minutes are ready.")
        #expect(said.pack == nil)
        #expect(said.nextChange == expires)

        _ = try await harness.dictate(seconds: 2)
        harness.server["account-1"] = .init(trial: 898, trialState: "active")
        await harness.minutes.refresh()
        #expect(try summary(harness).trialReady == nil)
    }

    @Test("trial and bought minutes are added up")
    func trialAndBought() {
        let expires = now.addingTimeInterval(3600)
        let status = MinutesStatus(
            available: true, paidSeconds: 30_000, trialSeconds: 900,
            trialState: .active, trialExpiresAt: expires)

        let said = MinutesSummary(status: status, now: now)

        #expect(said.total == "515 minutes")
        #expect(said.breakdown == ["15 free minutes, until \(until(expires))", "500 bought"])
        // Nobody just started it here.
        #expect(said.trialReady == nil)
    }

    @Test("at expiry only the bought minutes are left, with no breakdown")
    func expired() {
        let expires = now.addingTimeInterval(60)
        let status = MinutesStatus(
            available: true, paidSeconds: 600, trialSeconds: 900,
            trialState: .active, trialExpiresAt: expires)
        #expect(MinutesSummary(status: status, now: now).nextChange == expires)

        let after = MinutesSummary(
            status: status, startedTrialSeconds: 900, now: expires.addingTimeInterval(1))

        #expect(after.total == "10 minutes")
        #expect(after.breakdown.isEmpty)
        #expect(after.trialReady == nil)
        #expect(after.nextChange == nil)
    }

    @Test("bought minutes alone are one number", arguments: [nil, MinutesTrialState.usedUp, .expired])
    func boughtOnly(trial: MinutesTrialState?) {
        let status = MinutesStatus(available: true, paidSeconds: 30_000, trialState: trial)

        let said = MinutesSummary(status: status, now: now)

        #expect(said.total == "500 minutes")
        #expect(said.breakdown.isEmpty)
        #expect(said.trialReady == nil)
        #expect(said.pack == nil)
    }

    @Test("a pack on its way is named apart from an active trial")
    func pendingDuringTrial() async throws {
        let harness = try await signedIn()
        await harness.minutes.startTrial()
        _ = try await harness.gateway.purchasePack(minutePacks[0])

        let said = try summary(harness)

        #expect(said.total == "15 minutes")
        #expect(said.breakdown.last == "0 bought")
        #expect(said.trialReady == "Your 15 free minutes are ready.")
        #expect(said.pack?.title == "Your 500 minutes haven\u{2019}t arrived yet")

        harness.server["account-1"] = .init(paid: 30_000, trial: 900, trialState: "active")
        await harness.minutes.refresh()
        #expect(try summary(harness).pack == nil)
        #expect(try summary(harness).total == "515 minutes")
    }

    @Test("an abandoned checkout is not called paid, and goes away after a day")
    func abandoned() async throws {
        let harness = try await signedIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        _ = try await harness.gateway.purchasePack(minutePacks[0])

        let later = try summary(harness, at: Date().addingTimeInterval(PendingPacks.stillComingFor + 1))

        // Opening checkout twice does not add up to twice as many.
        #expect(later.pack?.title == "The 500 minutes from your last checkout haven\u{2019}t arrived")
        #expect(later.pack?.detail == "If you didn\u{2019}t finish checkout, there\u{2019}s nothing to do. "
            + "If you paid, email support@uttr.stream with your receipt.")
        #expect(try summary(harness, at: Date().addingTimeInterval(PendingPacks.lifetime + 1)).pack == nil)
    }

    @Test("after one of two checkouts arrives, the other is called another")
    func another() async throws {
        let harness = try await signedIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        harness.server["account-1"] = .init(paid: 30_000)
        await harness.minutes.refresh()

        #expect(try summary(harness).pack?.title == "Another 500 minutes you checked out haven\u{2019}t arrived yet")
    }

    @Test("a pack still due is named after a relaunch, and only to its account")
    func relaunch() async throws {
        let first = try await signedIn()
        _ = try await first.gateway.purchasePack(minutePacks[1])

        let relaunched = MinutesHarness(defaults: first.defaults, server: first.server)
        try await relaunched.signIn()
        #expect(relaunched.minutes.duePack?.seconds == 60_000)

        try await relaunched.signIn("account-2")
        #expect(relaunched.minutes.duePack == nil)
    }
}
