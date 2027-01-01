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
            status: try #require(harness.minutes.status), waitingSince: harness.minutes.waitingPackSince,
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

    private let waiting = "Waiting for your payment to be confirmed"
    private let ignore = "If you didn\u{2019}t finish checkout, ignore this."

    /// Opens a pack's checkout and comes back from it, with or without paying.
    private func checkOut(_ harness: MinutesHarness) async throws {
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        _ = await harness.gateway.handleCallbackURL(try minutesReturnLink())
        await harness.backgroundChecks()
    }

    @Test("opening checkout says nothing; coming back says only that no payment is confirmed yet")
    func returnedOnly() async throws {
        let harness = try await signedIn()
        await harness.minutes.startTrial()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        #expect(try summary(harness).pack == nil)

        let outcome = await harness.gateway.handleCallbackURL(try minutesReturnLink())
        let said = try summary(harness)

        #expect(said.pack == MinutesSummary.PackNote(title: waiting, detail: ignore))
        #expect(said.total == "15 minutes")
        #expect(said.trialReady == "Your 15 free minutes are ready.")
        #expect(PurchaseFeedback.message(for: outcome)?.title == waiting)
    }

    @Test("after the checks give up it says what to do, and goes after a day")
    func givenUp() async throws {
        let harness = try await signedIn()
        try await checkOut(harness)

        let later = try summary(harness, at: Date().addingTimeInterval(PendingPacks.stillComingFor + 1))

        #expect(later.pack?.title == "No payment has been confirmed")
        #expect(later.pack?.detail == ignore + " If you paid, email support@uttr.stream with your receipt.")
        #expect(try summary(harness, at: Date().addingTimeInterval(PendingPacks.lifetime + 1)).pack == nil)
    }

    @Test("many tries leave one note, and after an arrival none; a second pack is still announced")
    func retries() async throws {
        let harness = try await signedIn()
        for _ in 1...7 { try await checkOut(harness) }
        #expect(try summary(harness).pack?.title == waiting)

        harness.server["account-1"] = .init(paid: 30_000)
        await harness.minutes.refresh()
        await harness.minutes.refresh()
        #expect(try summary(harness).pack == nil)
        #expect(harness.arrived == [.minutesAdded(paidSeconds: 30_000, switched: true)])

        harness.server["account-1"] = .init(paid: 60_000)
        await harness.minutes.refresh()
        #expect(try summary(harness).pack == nil)
        #expect(harness.arrived.count == 2)
        #expect(harness.arrived.last == .minutesAdded(paidSeconds: 60_000, switched: true))
        #expect(harness.store.settings.cloudTranscription.source == .minutes)
    }

    @Test("a dismissed note stays away, and the minutes are still noticed")
    func dismissed() async throws {
        let harness = try await signedIn()
        try await checkOut(harness)
        harness.minutes.dismissPackNote()
        #expect(try summary(harness).pack == nil)
        _ = await harness.gateway.handleCallbackURL(try minutesReturnLink())
        #expect(try summary(harness).pack == nil)

        let relaunched = MinutesHarness(defaults: harness.defaults, server: harness.server)
        try await relaunched.signIn()
        #expect(relaunched.minutes.waitingPackSince == nil)
        await relaunched.backgroundChecks()
        harness.server["account-1"] = .init(paid: 30_000)
        await relaunched.minutes.refresh()
        #expect(relaunched.arrived == [.minutesAdded(paidSeconds: 30_000, switched: true)])
    }

    @Test("minutes held for a recording and given back are not an arrival")
    func givenBack() async throws {
        let harness = try await signedIn(paid: 1_000)
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        for paid in [695, 1_000] {
            harness.server["account-1"] = .init(paid: paid)
            await harness.minutes.refresh()
        }
        #expect(harness.arrived.isEmpty)
    }

    @Test("a stored record that counted several packs loads quietly and reports once")
    func oldRecord() async throws {
        let defaults = MemoryDefaults()
        let started = Date().timeIntervalSinceReferenceDate
        defaults.set(
            """
            {"account-1":{"paidSeconds":0,"expected":[30000,30000,30000,30000,30000,30000,30000],\
            "hadAccess":true,"started":\(started),"awaitsReturn":true,"anotherArrived":true}}
            """,
            forKey: "com.uttr.pendingMinutesPurchase")
        let harness = MinutesHarness(defaults: defaults)
        try await harness.signIn()
        await harness.backgroundChecks()
        #expect(harness.gateway.packs.record(for: "account-1") != nil)
        #expect(try summary(harness).pack == nil)

        for paid in [30_000, 30_000] {
            harness.server["account-1"] = .init(paid: paid)
            await harness.minutes.refresh()
        }
        #expect(harness.arrived.count == 1)
        #expect(try summary(harness).pack == nil)
    }

    @Test("the note belongs to its account and survives a relaunch")
    func relaunch() async throws {
        let first = try await signedIn()
        try await checkOut(first)

        let relaunched = MinutesHarness(defaults: first.defaults, server: first.server)
        try await relaunched.signIn()
        #expect(relaunched.minutes.waitingPackSince != nil)

        try await relaunched.signIn("account-2")
        #expect(relaunched.minutes.waitingPackSince == nil)
    }
}
