import Foundation
import Testing
@testable import Uttr

@Suite("Minutes alerts", .timeLimit(.minutes(1)))
@MainActor
struct MinutesAlertTests {
    private func harness(paid: Int = 600) async throws -> MinutesHarness {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: paid)
        try await harness.signIn()
        await harness.minutes.refresh()
        harness.minutes.useMinutes()
        return harness
    }

    private func fail(_ harness: MinutesHarness, _ code: String, _ status: Int) async {
        harness.server.transcribeFailures = [(code, status)]
        _ = try? await harness.dictate()
        harness.minutes.announceIfNeeded()
    }

    @Test("what the user cannot fix only shows in the menu", arguments: [
        ("account_limit", 429), ("service_limit", 503), ("transcription_failed", 502),
        ("unavailable", 503), ("not_allowed", 403),
    ])
    func menuOnly(code: String, status: Int) async throws {
        let harness = try await harness()
        await fail(harness, code, status)
        #expect(harness.announced.isEmpty)
        #expect(harness.minutes.currentProblem != nil)
    }

    @Test("a lost connection only shows in the menu")
    func offline() async throws {
        let harness = try await harness()
        harness.server.failure = URLError(.notConnectedToInternet)
        _ = try? await harness.dictate()
        harness.minutes.announceIfNeeded()
        #expect(harness.announced.isEmpty)
        #expect(harness.minutes.currentProblem?.error == .offline)
    }

    @Test("running out alerts once, even with dictations that work in between")
    func onceUntilAdded() async throws {
        let harness = try await harness(paid: 2)
        await fail(harness, "no_minutes", 402)
        _ = try await harness.dictate()
        #expect(harness.minutes.currentProblem == nil)
        await fail(harness, "no_minutes", 402)
        #expect(harness.announced == [.noMinutes])
    }

    @Test("the alert is remembered across a relaunch")
    func relaunch() async throws {
        let first = try await harness(paid: 0)
        await fail(first, "no_minutes", 402)
        let relaunched = MinutesHarness(defaults: first.defaults, server: first.server)
        try await relaunched.signIn()
        await relaunched.minutes.refresh()
        await fail(relaunched, "no_minutes", 402)
        #expect(relaunched.announced.isEmpty)
    }

    @Test("minutes added, here or elsewhere, allow the next alert")
    func addedElsewhere() async throws {
        let harness = try await harness(paid: 0)
        await fail(harness, "no_minutes", 402)
        await harness.minutes.refresh()
        harness.server["account-1"] = .init(paid: 600)
        await harness.minutes.refresh()
        await fail(harness, "no_minutes", 402)
        #expect(harness.announced == [.noMinutes, .noMinutes])
    }

    @Test("a sign-in problem alerts once until the user signs in again")
    func signIn() async throws {
        let harness = try await harness()
        await fail(harness, "unauthorized", 401)
        _ = try await harness.dictate()
        await fail(harness, "unauthorized", 401)
        #expect(harness.announced == [.unauthorized])

        await harness.account.signOut()
        try await harness.signIn()
        await fail(harness, "unauthorized", 401)
        #expect(harness.announced == [.unauthorized, .unauthorized])
    }
}

@Suite("Quiet moment", .timeLimit(.minutes(1)))
@MainActor
struct QuietMomentTests {
    @MainActor
    private final class Dictation {
        var isBusy = false
        var duringPause: () -> Void = {}
        var shown = 0
        private(set) var pauses = 0
        private var made: QuietMoment?

        var moment: QuietMoment {
            if let made { return made }
            let moment = QuietMoment(
                isBusy: { [unowned self] in isBusy },
                pause: { [unowned self] in await paused() })
            made = moment
            return moment
        }

        private func paused() async {
            pauses += 1
            duringPause()
            await Task.yield()
        }

        func alert() {
            moment.run { [unowned self] in shown += 1 }
        }

        func settle() async {
            for _ in 0..<20 { await Task.yield() }
        }
    }

    @Test("an alert waits for the dictation to end")
    func waits() async {
        let dictation = Dictation()
        dictation.isBusy = true
        dictation.alert()
        await dictation.settle()
        #expect(dictation.shown == 0)

        dictation.isBusy = false
        dictation.moment.stateChanged()
        await dictation.settle()
        #expect(dictation.shown == 1)
    }

    @Test("a recording that starts during the pause holds it back again")
    func startsDuringPause() async {
        let dictation = Dictation()
        dictation.duringPause = { [unowned dictation] in
            if dictation.pauses == 1 { dictation.isBusy = true }
        }
        dictation.alert()
        await dictation.settle()
        #expect(dictation.shown == 0)

        dictation.isBusy = false
        dictation.moment.stateChanged()
        await dictation.settle()
        #expect(dictation.shown == 1)
    }
}
