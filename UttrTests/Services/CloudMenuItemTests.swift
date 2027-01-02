import Foundation
import Testing
@testable import Uttr

@Suite("The menu's cloud dictation line", .timeLimit(.minutes(1)))
@MainActor
struct CloudMenuItemTests {
    private let now = Date()
    private let offer = MinutesTrialOffer(seconds: 900, hours: 24)

    private func title(
        plan: Bool = false, _ minutes: MinutesStatus?, offersPacks: Bool = false
    ) -> String? {
        CloudMenuItem(hasPlan: plan, minutes: minutes, offersPacks: offersPacks, now: now)?.title
    }

    @Test("names what each person can do next")
    func titles() {
        let tryFree = MinutesStatus(available: true, trialOffer: offer)
        let used = MinutesStatus(available: true, trialState: .usedUp)
        let bought = MinutesStatus(available: true, paidSeconds: 28_800)

        #expect(title(tryFree) == "✦ Try Cloud Dictation Free…")
        #expect(title(used) == "✦ Get Cloud Dictation…")
        #expect(title(nil) == "✦ Get Cloud Dictation…")
        #expect(title(bought) == "480 minutes left")
        #expect(title(plan: true, bought) == "480 minutes left")
        #expect(title(plan: true, nil) == nil)
        #expect(title(plan: true, tryFree) == nil)
    }

    @Test("an expired trial is not counted")
    func expiredTrial() {
        let status = MinutesStatus(
            available: true, trialSeconds: 900, trialState: .active,
            trialExpiresAt: now.addingTimeInterval(-1))
        #expect(title(status) == "✦ Get Cloud Dictation…")
    }

    @Test("does not repeat Get More Minutes")
    func noDuplicate() {
        #expect(title(MinutesStatus(available: true), offersPacks: true) == nil)
    }

    @Test("the balance is asked for without opening Settings, sooner after a failure")
    func keepsFresh() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 30_000)
        try await harness.signIn()
        var pauses: [Duration] = []

        await harness.minutes.keepFresh { pauses.append($0); throw CancellationError() }
        #expect(harness.minutes.status?.paidSeconds == 30_000)

        harness.server.statusFailure = ("unavailable", 503)
        await harness.minutes.keepFresh { pauses.append($0); throw CancellationError() }
        #expect(pauses == [.seconds(21_600), .seconds(300)])
    }
}
