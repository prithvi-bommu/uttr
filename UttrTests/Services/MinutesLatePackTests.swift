import Foundation
import Testing
@testable import Uttr

@Suite("Packs that arrive late", .timeLimit(.minutes(1)))
@MainActor
struct MinutesLatePackTests {
    private func added(_ seconds: Int) -> RedemptionOutcome {
        .minutesAdded(paidSeconds: seconds, switched: true)
    }

    private func bought(_ packs: [MinutePack] = [minutePacks[0]]) async throws -> MinutesHarness {
        let harness = MinutesHarness()
        try await harness.signIn()
        for pack in packs {
            _ = try await harness.gateway.purchasePack(pack)
        }
        return harness
    }

    @Test("after the return gives up, a background check completes it once")
    func late() async throws {
        let harness = try await bought()
        let server = harness.server
        harness.duringPause = { [unowned harness] in
            if harness.pauses.last == .seconds(60) { server["account-1"] = .init(paid: 30_000) }
        }

        #expect(await harness.gateway.handleCallbackURL(try minutesReturnLink()) == .minutesPending)
        await harness.backgroundChecks()
        await harness.minutes.refresh()

        #expect(harness.arrived == [added(30_000)])
        #expect(harness.store.settings.cloudTranscription.source == .minutes)
        // The balance is still watched, for a second pack that was paid for.
        #expect(harness.pauses.contains(.seconds(240)))
        #expect(await harness.gateway.handleCallbackURL(try minutesReturnLink()) == .notRedemptionLink)
    }

    @Test("the background checks stop after a few minutes")
    func givesUp() async throws {
        let harness = try await bought()
        _ = await harness.gateway.handleCallbackURL(try minutesReturnLink())
        await harness.backgroundChecks()
        #expect(harness.pauses.suffix(PendingPacks.backgroundDelays.count) == PendingPacks.backgroundDelays[...])
        #expect(harness.arrived.isEmpty)
    }

    @Test("any later refresh completes it, once")
    func laterRefresh() async throws {
        let harness = try await bought()
        harness.server["account-1"] = .init(paid: 30_000)
        await harness.minutes.refresh()
        await harness.minutes.refresh()
        #expect(harness.arrived == [added(30_000)])
    }

    @Test("it completes after a relaunch")
    func relaunch() async throws {
        let first = try await bought()
        first.server["account-1"] = .init(paid: 30_000)
        let relaunched = MinutesHarness(defaults: first.defaults, server: first.server)

        try await relaunched.signIn()
        await relaunched.backgroundChecks()

        #expect(relaunched.arrived == [added(30_000)])
        #expect(relaunched.store.settings.cloudTranscription.source == .minutes)
    }

    @Test("two packs bought in a row are each reported when they come")
    func twoPacks() async throws {
        let harness = try await bought(minutePacks)
        for paid in [30_000, 90_000, 90_000] {
            harness.server["account-1"] = .init(paid: paid)
            await harness.minutes.refresh()
        }
        #expect(harness.arrived == [added(30_000), added(90_000)])
        #expect(harness.gateway.packs.record(for: "account-1")?.isWaiting == false)
    }

    @Test("two packs that land together are reported once")
    func together() async throws {
        let harness = try await bought(minutePacks)
        harness.server["account-1"] = .init(paid: 90_000)
        await harness.minutes.refresh()
        #expect(harness.arrived == [added(90_000)])
        #expect(harness.gateway.packs.record(for: "account-1")?.isWaiting == false)
    }

    @Test("buying again reports the earlier pack that had already landed")
    func secondAfterFirstLanded() async throws {
        let harness = try await bought()
        harness.server["account-1"] = .init(paid: 30_000)
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        #expect(harness.arrived == [added(30_000)])
        harness.server["account-1"] = .init(paid: 60_000)
        await harness.minutes.refresh()
        #expect(harness.arrived == [added(30_000), added(60_000)])
    }

    @Test("minutes used while waiting do not hide the pack")
    func usedWhileWaiting() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 50_000)
        try await harness.signIn()
        _ = try await harness.gateway.purchasePack(minutePacks[0])
        for paid in [10_000, 40_000] {
            harness.server["account-1"] = .init(paid: paid)
            await harness.minutes.refresh()
        }
        #expect(harness.arrived == [added(40_000)])
    }

    @Test("an abandoned checkout changes nothing and is forgotten")
    func abandoned() async throws {
        let harness = try await bought()
        await harness.minutes.refresh()
        #expect(harness.arrived.isEmpty)
        #expect(harness.store.settings.cloudTranscription.source == .ownKey)

        let tomorrow = PendingPacks(
            defaults: harness.defaults, minutes: harness.minutes, pause: { _ in },
            now: { Date().addingTimeInterval(PendingPacks.lifetime + 1) })
        #expect(tomorrow.record(for: "account-1") == nil)
        #expect(!tomorrow.anyAwaitsReturn)
    }

    @Test("a subscription checkout afterwards does not lose a paid pack")
    func subscriptionInBetween() async throws {
        let harness = try await bought()
        _ = try await harness.gateway.purchase(harness.monthly)
        await harness.backgroundChecks()
        harness.server["account-1"] = .init(paid: 30_000)
        await harness.minutes.refresh()
        #expect(harness.arrived == [added(30_000)])
    }

    @Test("a pack paid for is reported even if its return looks like the subscription's")
    func returnAfterSubscriptionCheckout() async throws {
        let harness = try await bought()
        _ = try await harness.gateway.purchase(harness.monthly)
        await harness.backgroundChecks()
        harness.server["account-1"] = .init(paid: 30_000)
        #expect(await harness.gateway.handleCallbackURL(try minutesReturnLink()) == added(30_000))
        #expect(harness.arrived.isEmpty)
    }
}
