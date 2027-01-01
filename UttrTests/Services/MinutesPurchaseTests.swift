import Foundation
import Testing
@testable import Uttr

// MARK: - Availability and accounts

@Suite("Minutes availability and accounts", .timeLimit(.minutes(1)))
@MainActor
struct MinutesAccountTests {
    private func expectNothing(_ harness: MinutesHarness) {
        #expect(!harness.minutes.isOffered)
        #expect(!harness.minutes.isShown)
        #expect(harness.minutes.currentProblem == nil)
        #expect(harness.minutes.deletionWarning == nil)
        #expect(!harness.minutes.offersSwitch)
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)
        #expect(harness.selectionChanges == 0)
        #expect(harness.announced.isEmpty)
    }

    @Test("a server that says no offers nothing and changes nothing")
    func refused() async throws {
        let harness = MinutesHarness()
        harness.server.available = false
        await harness.minutes.refresh()
        expectNothing(harness)
        try await harness.signIn()
        await harness.minutes.refresh()
        expectNothing(harness)
    }

    @Test("a missing or unreachable server offers nothing", arguments: [false, true])
    func missing(offline: Bool) async throws {
        let harness = MinutesHarness()
        if offline {
            harness.server.failure = URLError(.notConnectedToInternet)
        } else {
            harness.server.statusFailure = ("not_found", 404)
        }
        try await harness.signIn()
        await harness.minutes.refresh()
        expectNothing(harness)
    }

    @Test("signed out, an available server offers the minutePacks")
    func signedOutOffer() async {
        let harness = MinutesHarness()
        await harness.minutes.refresh()
        #expect(harness.minutes.isOffered)
        #expect(harness.minutes.status?.trialOffer == nil)
    }

    @Test("going offline withdraws the offer but keeps this account's last balance")
    func offlineLater() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 600)
        try await harness.signIn()
        await harness.minutes.refresh()
        harness.server.failure = URLError(.notConnectedToInternet)
        await harness.minutes.refresh()
        #expect(!harness.minutes.isOffered)
        #expect(harness.minutes.status?.paidSeconds == 600)
    }

    @Test("one account's balance is never shown under another")
    func perAccount() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 600)
        try await harness.signIn("account-1")
        await harness.minutes.refresh()
        try await harness.signIn("account-2")
        #expect(harness.minutes.status == nil)
        await harness.account.signOut()
        #expect(harness.minutes.status == nil)
    }

    @Test("an answer that arrives after an account change is ignored")
    func lateAnswer() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 600)
        try await harness.signIn("account-1")
        let account = harness.account
        harness.server.hold = { @MainActor in
            account.accountID = "account-2"
            try? await account.signIn(with: .apple)
        }
        #expect(await harness.minutes.refresh() == nil)
        #expect(harness.minutes.status == nil)
        #expect(!harness.minutes.isOffered)
    }

    @Test("a transcript for the old account does not touch the new one")
    func lateTranscript() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 600)
        harness.server["account-2"] = .init(paid: 5)
        try await harness.signIn("account-1")
        await harness.minutes.refresh()
        let transcriber = harness.minutes.makeTranscriber()
        let account = harness.account
        harness.server.hold = { @MainActor in
            guard account.state.account?.id == "account-1" else { return }
            account.accountID = "account-2"
            try? await account.signIn(with: .apple)
        }
        _ = try await transcriber.transcribeRecording(minutesAudio(seconds: 2))
        harness.server.hold = nil
        await harness.minutes.refresh()
        #expect(harness.minutes.status?.paidSeconds == 5)
    }

    @Test("a dictation started under one account never uses another's token")
    func tokenBoundToAccount() async throws {
        let harness = MinutesHarness()
        harness.server["account-2"] = .init(paid: 600)
        try await harness.signIn("account-1")
        let transcriber = harness.minutes.makeTranscriber()
        try await harness.signIn("account-2")
        await #expect(throws: MinutesError.signedOut) {
            try await transcriber.transcribeRecording(minutesAudio(seconds: 2))
        }
        #expect(harness.server.uploads.isEmpty)
        #expect(harness.announced.isEmpty)
    }

    @Test("deleting an account warns about the minutes left")
    func deletionWarning() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 750)
        try await harness.signIn()
        let section = AccountSectionModel(paymentGateway: harness.gateway)
        #expect(!section.deletionWarning.contains("minutes"))
        await harness.minutes.refresh()
        #expect(section.deletionWarning.contains("12 minutes of Uttr minutes left"))
    }
}

// MARK: - Buying and the trial

@Suite("Buying minutes", .timeLimit(.minutes(1)))
@MainActor
struct MinutesPurchaseTests {
    @Test("a pack can be bought again and again, with or without Uttr Pro", arguments: [false, true])
    func repeatable(pro: Bool) async throws {
        let harness = MinutesHarness()
        if pro { harness.billing.entitlements["account-1"] = FakeBillingClient.pro }
        try await harness.signIn()
        for _ in 1...2 {
            guard case .pending = try await harness.gateway.purchasePack(minutePacks[0]) else {
                Issue.record("checkout did not open")
                return
            }
        }
        #expect(harness.opened.map(\.absoluteString) == Array(
            repeating: "https://pay.rev.cat/sandbox/token/account-1?package_id=minutes_500", count: 2))
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess == pro)
    }

    @Test("signed out, the pack asks for sign-in and then opens its checkout")
    func signInFirst() async {
        let harness = MinutesHarness()
        await #expect(throws: PaymentError.self) { try await harness.gateway.purchasePack(minutePacks[1]) }
        let model = PaywallModel(paymentGateway: harness.gateway)
        await model.choose(minutePacks[1])
        #expect(model.packAwaitingSignIn == minutePacks[1])
        #expect(harness.opened.isEmpty)
        await model.signIn(with: .apple)
        #expect(model.packCheckoutStarted)
        #expect(harness.opened.map(\.absoluteString)
            == ["https://pay.rev.cat/sandbox/token/account-1?package_id=minutes_1000"])
    }

    @Test("checkout does not open when minutes are unavailable")
    func unavailable() async throws {
        let harness = MinutesHarness()
        harness.server.available = false
        try await harness.signIn()
        await #expect(throws: PaymentError.self) { try await harness.gateway.purchasePack(minutePacks[0]) }
        #expect(harness.opened.isEmpty)
    }

    @Test("the return waits for the balance to go up, then turns minutes on")
    func arrives() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 60)
        try await harness.signIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        #expect(harness.minutes.status?.paidSeconds == 60)
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)
        let server = harness.server
        harness.duringPause = { [unowned harness] in
            if harness.pauses.count == 3 { server["account-1"] = .init(paid: 30_060) }
        }

        let outcome = await harness.gateway.handleCallbackURL(try minutesReturnLink())

        #expect(outcome == .minutesAdded(paidSeconds: 30_060, switched: true))
        #expect(harness.pauses.count == 3)
        #expect(harness.store.settings.transcriptionEngine == .cloud)
        #expect(harness.store.settings.cloudTranscription.source == .minutes)
        #expect(harness.selectionChanges == 1)
    }

    @Test("a late pack says it will appear shortly, and grants nothing")
    func late() async throws {
        let harness = MinutesHarness()
        try await harness.signIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        let outcome = await harness.gateway.handleCallbackURL(try minutesReturnLink())
        #expect(outcome == .minutesPending)
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)
        #expect(!harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    @Test("an account change during the wait does not report the other account's minutes")
    func switchedDuringWait() async throws {
        let harness = MinutesHarness()
        harness.server["account-2"] = .init(paid: 9_000)
        try await harness.signIn("account-1")
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        harness.duringPause = { [unowned harness] in
            if harness.account.state.account?.id == "account-1" { try? await harness.signIn("account-2") }
        }
        #expect(await harness.gateway.handleCallbackURL(try minutesReturnLink()) == .minutesPending)
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)

        // It is still due to the first account, and completes when that one is back.
        harness.server["account-1"] = .init(paid: 30_000)
        await harness.minutes.refresh()
        #expect(harness.arrived.isEmpty)
        harness.duringPause = nil
        try await harness.signIn("account-1")
        await harness.backgroundChecks()
        #expect(harness.arrived == [.minutesAdded(paidSeconds: 30_000, switched: true)])
    }

    @Test("someone with Pro and their own key is asked before switching")
    func proKeepsOwnKey() async throws {
        let harness = MinutesHarness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try harness.useOwnKey()
        try await harness.signIn()
        _ = try await harness.gateway.purchasePack(minutePacks[1])
        harness.server["account-1"] = .init(paid: 60_000)

        let outcome = await harness.gateway.handleCallbackURL(try minutesReturnLink())

        #expect(outcome == .minutesAdded(paidSeconds: 60_000, switched: false))
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)
        #expect(harness.minutes.offersSwitch)
        harness.minutes.useMinutes()
        #expect(harness.store.settings.cloudTranscription.source == .minutes)
        #expect(!harness.minutes.offersSwitch)
    }

    @Test("messages about a pack never speak of a subscription")
    func messages() {
        let outcomes: [RedemptionOutcome] = [
            .minutesAdded(paidSeconds: 600, switched: true), .minutesAdded(paidSeconds: 600, switched: false),
            .minutesPending, .minutesReturnedSignedOut,
        ]
        for outcome in outcomes {
            let message = PurchaseFeedback.message(for: outcome)
            // The tab the balance is on is called Subscription.
            let text = "\(message?.title ?? "") \(message?.body ?? "")"
                .replacingOccurrences(of: "Settings \u{2192} Subscription", with: "")
                .lowercased()
            #expect(message != nil)
            #expect(!text.contains("subscri") && !text.contains("uttr pro"))
        }
    }

    @Test("choosing a subscription forgets a pack left unfinished")
    func subscriptionAfterPack() async throws {
        let harness = MinutesHarness()
        try await harness.signIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        _ = try await harness.gateway.purchase(harness.monthly)
        harness.billing.refreshesUntilPurchaseAppears = 1
        #expect(await harness.gateway.handleCallbackURL(try minutesReturnLink()) == .granted)
    }

    @Test("the trial starts once and turns minutes on")
    func trial() async throws {
        let harness = MinutesHarness()
        try await harness.signIn()
        await harness.minutes.refresh()
        #expect(harness.minutes.status?.trialOffer == MinutesTrialOffer(seconds: 900, hours: 24))

        await harness.minutes.startTrial()

        #expect(harness.minutes.status?.trialOffer == nil)
        #expect(harness.minutes.status?.usableSeconds() == 900)
        #expect(harness.store.settings.cloudTranscription.source == .minutes)
        await harness.minutes.startTrial()
        #expect(harness.minutes.errorMessage == "This account has already had its free trial.")
    }
}
