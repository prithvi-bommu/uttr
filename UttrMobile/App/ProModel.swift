import Combine
import EntitlementKitCore
import Foundation
import Observation

/// Uttr Pro on this iPhone: its status, buying it and restoring it.
///
/// Buying needs no account, because Apple does not allow asking for one. Signing
/// in later moves the purchase to the account, so that the Mac has it too.
@MainActor
@Observable
final class ProModel {
    private(set) var status: EntitlementStatus
    private(set) var plans: [ProPlan] = []
    private(set) var isFromAppStore = false
    private(set) var isLoadingPlans = false
    private(set) var isBusy = false
    private(set) var message: String?

    /// False until the app has its RevenueCat key.
    let isAvailable: Bool

    private let billing: any ProBilling
    private let account: any AccountService
    private let defaults: UserDefaults
    @ObservationIgnored private var updates: AnyCancellable?
    @ObservationIgnored private var lastFollow: Task<Void, Never>?

    /// The account this iPhone is billed as.
    private static let accountKey = "com.uttr.billing.accountID"
    /// Set when Pro was bought signed out and still has to move to the account.
    private static let claimKey = "com.uttr.billing.claimsPurchase"

    init(
        billing: any ProBilling, account: any AccountService, isAvailable: Bool = true,
        defaults: UserDefaults = .standard
    ) {
        self.billing = billing
        self.account = account
        self.isAvailable = isAvailable
        self.defaults = defaults
        status = billing.status
        guard isAvailable else { return }
        updates = billing.statusUpdates.sink { [weak self] status in self?.status = status }
        account.onAccountChange = { [weak self] in
            Task { await self?.followAccount() }
        }
    }

    static func live(account: any AccountService) -> ProModel {
        let key = AccountModel.isTesting ? "" : RevenueCatBilling.apiKey
        return ProModel(billing: RevenueCatBilling(apiKey: key), account: account, isAvailable: !key.isEmpty)
    }

    var summary: String {
        switch status {
        case .free: "Not subscribed"
        case .expired: "Ended"
        case .trial, .subscribed, .grace, .lifetime: "Active"
        }
    }

    var isSignedIn: Bool { account.state.account != nil }

    // MARK: - Following the account

    func start() {
        guard isAvailable else { return }
        enqueue { await self.billing.configure() }
    }

    /// Makes billing follow the account. Safe to repeat: it finishes whatever an
    /// earlier try could not, such as while offline.
    func followAccount() async {
        guard isAvailable else { return }
        await enqueue { await self.follow() }.value
    }

    /// One at a time, in order, and never before `configure()`.
    @discardableResult
    private func enqueue(_ step: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = lastFollow
        let task = Task {
            await previous?.value
            await step()
        }
        lastFollow = task
        return task
    }

    private func follow() async {
        let previous = defaults.string(forKey: Self.accountKey)
        switch account.state {
        case .signedIn(let signedIn):
            if let previous, previous != signedIn.id {
                // Never give one account's subscription to another.
                await leaveAccount()
            } else if previous == nil, billing.appUserID != signedIn.id, billing.status.hasAccess {
                defaults.set(true, forKey: Self.claimKey)
            }
            if billing.appUserID != signedIn.id {
                guard await billing.adopt(appUserID: signedIn.id) else { return }
            }
            defaults.set(signedIn.id, forKey: Self.accountKey)
            if defaults.bool(forKey: Self.claimKey), (try? await billing.claimPurchases()) != nil {
                defaults.removeObject(forKey: Self.claimKey)
                await billing.refresh()
            }
        case .signedOut:
            if previous != nil { await leaveAccount() }
        case .restoring, .signingIn:
            break
        }
    }

    private func leaveAccount() async {
        await billing.logOut()
        defaults.removeObject(forKey: Self.accountKey)
        defaults.removeObject(forKey: Self.claimKey)
    }

    // MARK: - The Uttr Pro screen

    func load() async {
        message = nil
        await followAccount()
        isFromAppStore = status.hasAccess ? await billing.isFromAppStore() : false
        guard !status.hasAccess, plans.isEmpty, !isLoadingPlans else { return }
        isLoadingPlans = true
        defer { isLoadingPlans = false }
        do {
            plans = try await billing.plans()
            if plans.isEmpty { throw ProError.plansUnavailable }
        } catch {
            message = ProError.plansUnavailable.localizedDescription
        }
    }

    func purchase(_ plan: ProPlan) async {
        await run {
            // It may have been bought on another device a moment ago.
            try await self.checkStatus()
            guard !self.billing.status.hasAccess else {
                self.message = "You already have Uttr Pro."
                return
            }
            switch try await self.billing.purchase(plan) {
            case .cancelled:
                return
            case .pending:
                self.message = "Waiting for approval. Uttr Pro starts once the purchase is approved."
            case .bought:
                await self.billing.refresh()
                self.message = self.billing.status.hasAccess
                    ? "Thank you for subscribing."
                    : "Your purchase went through, but it is not showing yet. Tap Restore purchases in a minute."
            }
        }
    }

    func restore() async {
        await run {
            try await self.checkStatus()
            if !self.billing.status.hasAccess {
                try await self.billing.restore()
                await self.billing.refresh()
            }
            self.message = self.billing.status.hasAccess
                ? "Your subscription was found."
                : self.isSignedIn
                    ? "No subscription was found for this Uttr account or Apple Account."
                    : "No subscription was found for this Apple Account. If you have Uttr Pro elsewhere, sign in."
        }
    }

    /// Never charge or restore without knowing what the customer already has.
    private func checkStatus() async throws {
        await followAccount()
        if let id = account.state.account?.id, billing.appUserID != id { throw ProError.offline }
        guard await billing.refresh() else { throw ProError.offline }
    }

    private func run(_ action: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do { try await action() } catch { message = error.localizedDescription }
        status = billing.status
        isFromAppStore = status.hasAccess ? await billing.isFromAppStore() : false
    }
}
