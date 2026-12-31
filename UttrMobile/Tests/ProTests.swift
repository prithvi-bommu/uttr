import Combine
import EntitlementKitCore
import Foundation
import Testing
@testable import UttrMobile

/// Remembers who owns Pro, as RevenueCat does.
@MainActor
private final class FakeBilling: ProBilling {
    let subject = CurrentValueSubject<EntitlementStatus, Never>(.free)
    var status: EntitlementStatus { subject.value }
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> { subject.eraseToAnyPublisher() }
    var appUserID = "anonymous-1"
    var owners: Set<String> = []
    /// Whether this Apple Account has a subscription.
    var applePurchase = false
    var isOffline = false
    var claimFails = false
    var outcome = ProPurchase.bought
    private(set) var calls: [String] = []

    static let pro = EntitlementStatus.subscribed(planID: "annual", expiresAt: .distantFuture, willRenew: true)

    private func publish() { subject.send(owners.contains(appUserID) ? Self.pro : .free) }

    func configure() async { calls.append("configure") }
    func adopt(appUserID: String) async -> Bool {
        guard !isOffline else { return false }
        calls.append("adopt")
        self.appUserID = appUserID
        publish()
        return true
    }
    func logOut() async {
        calls.append("logOut")
        appUserID = "anonymous-2"
        publish()
    }
    func refresh() async -> Bool {
        guard !isOffline else { return false }
        publish()
        return true
    }
    func plans() async throws -> [ProPlan] {
        if isOffline { throw ProError.plansUnavailable }
        return [ProPlan(length: .annual, price: "$39.00"), ProPlan(length: .weekly, price: "$2.99")]
    }
    func purchase(_ plan: ProPlan) async throws -> ProPurchase {
        calls.append("purchase")
        if case .bought = outcome {
            applePurchase = true
            owners.insert(appUserID)
        }
        return outcome
    }
    func restore() async throws {
        calls.append("restore")
        if applePurchase { owners = [appUserID] }
    }
    func claimPurchases() async throws {
        calls.append("claim")
        if claimFails { throw ProError.offline }
        if applePurchase { owners = [appUserID] }
    }
    func isFromAppStore() async -> Bool { applePurchase }
}

@MainActor
private final class FakeAccount: AccountService {
    var state = AccountState.signedOut
    var onAccountChange: (@MainActor () -> Void)?
    func restore() async {}
    func signIn(with method: SignInMethod) async throws {}
    func signOut() async {}
    func connect(_ method: SignInMethod) async throws {}
    func deleteAccount() async throws {}

    func use(_ id: String?) {
        state = id.map { .signedIn(UttrAccount(id: $0, email: nil, method: .apple, connected: [.apple])) } ?? .signedOut
    }
}

@MainActor
@Suite("Uttr Pro")
struct ProTests {
    private let billing = FakeBilling()
    private let account = FakeAccount()
    private let defaults: UserDefaults
    private let annual = ProPlan(length: .annual, price: "$39.00")

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
    }

    private func model() -> ProModel { ProModel(billing: billing, account: account, defaults: defaults) }

    @Test("Buying works signed out, and signing in later moves it to the account")
    func buysThenSignsIn() async {
        let model = model()
        await model.load()
        #expect(model.plans.map(\.length) == [.annual, .weekly])
        await model.purchase(annual)
        #expect(model.status.hasAccess)
        #expect(model.isFromAppStore)

        account.use("me")
        await model.followAccount()
        #expect(billing.appUserID == "me")
        #expect(billing.owners == ["me"])
        #expect(model.status.hasAccess)
    }

    @Test("A move that failed is finished on a later try")
    func retriesMove() async {
        let first = model()
        await first.purchase(annual)
        account.use("me")
        billing.isOffline = true
        await first.followAccount()
        #expect(billing.appUserID == "anonymous-1")
        billing.isOffline = false
        billing.claimFails = true
        await first.followAccount()
        #expect(billing.owners == ["anonymous-1"])
        billing.claimFails = false
        // As after a relaunch.
        await model().followAccount()
        #expect(billing.owners == ["me"])
    }

    @Test("One account's subscription is never handed to the next")
    func switchesAccounts() async {
        let model = model()
        account.use("first")
        await model.followAccount()
        await model.purchase(annual)
        account.use(nil)
        await model.followAccount()
        #expect(!model.status.hasAccess)
        account.use("second")
        await model.followAccount()
        #expect(!model.status.hasAccess)
        #expect(billing.owners == ["first"])
        #expect(!billing.calls.contains("claim"))
    }

    @Test("Someone who has Pro from another device is not charged again")
    func alreadySubscribed() async {
        let model = model()
        account.use("me")
        await model.followAccount()
        billing.owners = ["me"]
        await model.purchase(annual)
        #expect(!billing.calls.contains("purchase"))
        #expect(model.message == "You already have Uttr Pro.")
        #expect(model.status.hasAccess)
        #expect(!model.isFromAppStore)
    }

    @Test("Nothing is charged when the subscription can't be checked")
    func offline() async {
        let model = model()
        billing.isOffline = true
        await model.load()
        #expect(model.message == ProError.plansUnavailable.errorDescription)
        await model.purchase(annual)
        #expect(!billing.calls.contains("purchase"))
        #expect(model.message == ProError.offline.errorDescription)
        account.use("me")
        await model.restore()
        #expect(!billing.calls.contains("restore"))
        #expect(!model.isBusy)
    }

    @Test("Cancelling says nothing; waiting for approval says so")
    func notBought() async {
        let model = model()
        billing.outcome = .cancelled
        await model.purchase(annual)
        #expect(model.message == nil)
        billing.outcome = .pending
        await model.purchase(annual)
        #expect(model.message?.contains("Waiting for approval") == true)
        #expect(!model.status.hasAccess)
    }

    @Test("Restoring finds this Apple Account's subscription, or says there is none")
    func restores() async {
        let model = model()
        await model.restore()
        #expect(model.message?.contains("No subscription was found") == true)
        billing.applePurchase = true
        await model.restore()
        #expect(model.status.hasAccess)
        #expect(model.message == "Your subscription was found.")
    }

    @Test("Billing is set up before it follows the account")
    func order() async {
        let model = model()
        account.use("me")
        model.start()
        await model.followAccount()
        #expect(billing.calls == ["configure", "adopt"])
    }

    @Test("Without its key, Pro stays hidden and does nothing")
    func unavailable() async {
        let model = ProModel(billing: billing, account: account, isAvailable: false, defaults: defaults)
        account.use("me")
        model.start()
        await model.followAccount()
        #expect(billing.calls.isEmpty)
        #expect(account.onAccountChange == nil)
    }
}
