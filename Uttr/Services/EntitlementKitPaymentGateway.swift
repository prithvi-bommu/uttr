import AppKit
import Combine
import EntitlementKitCore
import EntitlementKitRevenueCat
import Foundation
import OSLog
import RevenueCat

/// Bridges EntitlementKit's web-billing gateway to Uttr's `PaymentGateway`
/// protocol. Every other call site keeps using `SubscriptionStatus`.
///
/// Uttr ships as a Developer ID DMG, so StoreKit in-app purchase is not
/// available. Checkout happens in the browser and returns through a custom
/// URL scheme — see `handleCallbackURL(_:)`.
@MainActor @Observable
final class EntitlementKitPaymentGateway: PaymentGateway {
    private(set) var subscriptionStatus: SubscriptionStatus = .free
    let account: any AccountService
    let minutes: MinutesModel
    let packs: PendingPacks

    private let config: PricingConfig
    private let mapper: SubscriptionStatusMapper
    private let billing: WebBillingConfiguration?
    private let gateway: any BillingClient
    private let defaults: UserDefaults
    private let openURL: (URL) -> Void
    private let pause: @MainActor (Duration) async -> Void
    private let logger = Logger(subsystem: "com.uttr.app", category: "payment")

    @ObservationIgnored private var cancellables = Set<AnyCancellable>()

    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var switching: (accountID: String, task: Task<Bool, Never>)?

    /// The account billing was last switched to, so that signing out, even
    /// between launches, is told apart from never having signed in.
    private static let billingAccountKey = "com.uttr.billingAccountID"

    /// How long to wait for a new purchase to appear after checkout.
    private static let confirmationDelays: [Duration] = [0, 1, 2, 3, 5, 8].map { .seconds($0) }

    private static let installationIDKey = "com.uttr.installationID"

    /// Deliberately not the StoreKit gateway's `com.uttr.cachedSubscriptionStatus`.
    /// That key holds `SubscriptionStatus` JSON, which is shaped differently from
    /// the `EntitlementStatus` JSON written here: `.subscribed`/`.grace` encode a
    /// `plan` key rather than `planID`, so reusing the key would fail to decode
    /// and silently downgrade an offline subscriber to `.free`. The stale value is
    /// left in place so a real migration remains possible.
    private static let cachedStatusKey = "com.uttr.cachedEntitlementStatus"

    /// The provider's own link for the current customer.
    private var providerManagementURL: URL?

    var subscriptionManagementURL: URL? {
        providerManagementURL ?? config.customerPortalURL
    }

    func refreshManagementURL() async {
        let customer = gateway.appUserID
        let url = await gateway.managementURL()
        guard gateway.appUserID == customer else { return }
        providerManagementURL = url?.scheme?.lowercased() == "https" ? url : nil
    }

    convenience init(
        pricingConfig: PricingConfig, account: any AccountService, minutes: MinutesModel? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.init(
            pricingConfig: pricingConfig,
            account: account,
            billingClient: RevenueCatEntitlementGateway(
                apiKey: pricingConfig.revenueCatAPIKey,
                entitlementID: pricingConfig.entitlementID,
                // Uttr sells no lifetime plan, so no product ID maps to it here. The
                // adapter still treats an active entitlement with no expiration date
                // as lifetime (e.g. a dashboard-granted comp), and SubscriptionStatus
                // keeps that case for exactly that fallback.
                lifetimePlanIDs: [],
                identity: UserDefaultsInstallationIdentity(defaults: defaults, key: Self.installationIDKey),
                statusStore: UserDefaultsEntitlementStatusStore(defaults: defaults, key: Self.cachedStatusKey)
            ),
            minutes: minutes,
            defaults: defaults
        )
    }

    init(
        pricingConfig: PricingConfig,
        account: any AccountService,
        billingClient: any BillingClient,
        minutes: MinutesModel? = nil,
        defaults: UserDefaults = .standard,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        pause: @escaping @MainActor (Duration) async -> Void = { @MainActor in try? await Task.sleep(for: $0) }
    ) {
        self.config = pricingConfig
        self.minutes = minutes ?? .offline(account: account, packs: pricingConfig.minutePacks)
        self.packs = PendingPacks(defaults: defaults, minutes: self.minutes, pause: pause)
        self.mapper = SubscriptionStatusMapper(config: pricingConfig)
        self.billing = pricingConfig.webPurchaseURL.map { url in
            WebBillingConfiguration(
                purchaseLink: url,
                packageIDsByPlanID: pricingConfig.minutePacks.reduce(into: pricingConfig.packageIDsByPlanID) {
                    $0[$1.packageID] = $1.packageID
                },
                callbackScheme: pricingConfig.callbackScheme
            )
        }
        self.account = account
        self.gateway = billingClient
        self.defaults = defaults
        self.openURL = openURL
        self.pause = pause

        // The gateway restores its cached status during init, so seed from it
        // to avoid a frame of `.free` on launch.
        subscriptionStatus = mapper.subscriptionStatus(from: gateway.status)
        observeGateway()
        self.minutes.hasPremiumAccess = { [weak self] in self?.subscriptionStatus.hasPremiumAccess == true }
        self.minutes.onPaidBalance = { [packs] in packs.balanceSeen(accountID: $0, paidSeconds: $1) }
        account.onAccountChange = { [weak self] in
            self?.minutes.accountChanged()
            Task { await self?.syncAccount() }
        }
    }

    private func observeGateway() {
        gateway.statusUpdates
            .sink { [weak self] status in
                guard let self else { return }
                self.subscriptionStatus = self.mapper.subscriptionStatus(from: status)
            }
            .store(in: &cancellables)
    }

    // MARK: - Lifecycle

    func configure() async {
        Purchases.logLevel = .warn

        if let billing {
            for issue in billing.validationIssues {
                logger.error("Web billing misconfigured: \(String(describing: issue), privacy: .public)")
            }
        } else {
            logger.warning("No web purchase link configured — checkout is unavailable")
        }

        let startup = Task {
            // Local only, so an offline launch is not held up.
            await account.restore()
            await gateway.configure()
            await syncAccount()
        }
        self.startup = startup
        await startup.value
    }

    // MARK: - Account

    /// Makes billing follow the account.
    func syncAccount() async {
        let previous = defaults.string(forKey: Self.billingAccountKey)
        switch account.state {
        case .signedIn(let signedIn):
            if let previous, previous != signedIn.id {
                // Never show one account's subscription under another.
                await logOutBilling(of: previous)
                guard account.state.account?.id == signedIn.id else { return }
            }
            defaults.set(signedIn.id, forKey: Self.billingAccountKey)
            // A pack still due, from before a relaunch or an account change.
            packs.checkInBackground(for: signedIn.id, immediately: true)
            guard gateway.appUserID != signedIn.id else { return }
            if await !switchBilling(to: signedIn.id) {
                logger.warning("Could not switch billing to the account")
            }
        case .signedOut:
            guard let previous else { return }
            await logOutBilling(of: previous)
        case .restoring, .signingIn:
            break
        }
    }

    /// Callers that arrive while a switch to the same account is running wait
    /// for it. A second request would supersede the first, and whoever was
    /// waiting on that one would see it fail.
    private func switchBilling(to accountID: String) async -> Bool {
        if let switching, switching.accountID == accountID {
            return await switching.task.value
        }
        let task = Task { await gateway.adopt(appUserID: accountID) }
        switching = (accountID, task)
        let switched = await task.value
        if switching?.task == task { switching = nil }
        return switched
    }

    private func logOutBilling(of accountID: String) async {
        // A switch in progress is about to be superseded.
        switching = nil
        providerManagementURL = nil
        await gateway.logOut()
        if defaults.string(forKey: Self.billingAccountKey) == accountID {
            defaults.removeObject(forKey: Self.billingAccountKey)
        }
    }

    // MARK: - Checkout

    /// Opens the account's Web Purchase Link in the default browser. Opening
    /// checkout is not a purchase: access is granted only when the provider
    /// confirms it. Returns `.success` without opening anything when the account
    /// turns out to be subscribed already.
    func purchase(_ product: SubscriptionProduct) async throws -> PurchaseResult {
        guard let signedIn = account.state.account else { throw PaymentError.signInRequired }
        guard let billing else {
            throw PaymentError.purchaseFailed("Checkout is not configured in this build.")
        }

        // Never send someone to pay without knowing what the account already
        // owns: it may have been bought on another Mac a moment ago.
        await syncAccount()
        try requireStillSignedIn(as: signedIn)
        guard gateway.appUserID == signedIn.id else { throw PaymentError.networkError }
        let refreshed = await gateway.refresh()
        try requireStillSignedIn(as: signedIn)
        if gateway.status.hasAccess { return .success }
        guard refreshed else { throw PaymentError.networkError }
        packs.otherCheckoutOpened()

        let link = WebPurchaseLinkBuilder.buildURL(
            configuration: billing, planID: product.plan.rawValue, appUserID: signedIn.id)
        switch link {
        case .success(let url):
            openURL(url)
            return .pending
        case .failure(let error):
            logger.error("Could not build checkout link: \(String(describing: error), privacy: .public)")
            throw PaymentError.purchaseFailed("Could not open checkout. Please try again.")
        }
    }

    private func requireStillSignedIn(as expected: UttrAccount) throws {
        guard account.state.account?.id == expected.id else { throw PaymentError.accountChanged }
    }

    func restorePurchases() async throws -> RestoreResult {
        guard let signedIn = account.state.account else { throw PaymentError.signInRequired }
        await syncAccount()
        guard gateway.appUserID == signedIn.id else { throw PaymentError.networkError }
        let refreshed = await gateway.refresh()
        // A saved, unexpired subscription counts even when offline.
        if gateway.status.hasAccess { return .restored }
        guard refreshed else { throw PaymentError.networkError }
        return .nothingFound(signedIn)
    }

    /// Looks for a purchase just made, which the provider may show late.
    private func confirmSubscription() async -> Bool {
        for delay in Self.confirmationDelays {
            await pause(delay)
            guard let signedIn = account.state.account else { return false }
            await syncAccount()
            guard gateway.appUserID == signedIn.id else { continue }
            await gateway.refresh()
            if gateway.status.hasAccess { return true }
        }
        return false
    }

    func availableProducts() async -> [SubscriptionProduct] {
        // Best value first, shortest commitment last.
        let plans: [SubscriptionPlan] = [.annual, .monthly, .weekly]
        return plans.compactMap { plan in
            guard let price = config.displayPrices[plan.rawValue] else { return nil }
            let offersTrial = config.trialDurationDays > 0
            return SubscriptionProduct(
                id: productID(for: plan),
                plan: plan,
                localizedPrice: price,
                localizedPeriod: period(for: plan),
                hasFreeTrial: offersTrial,
                trialDuration: offersTrial ? "\(config.trialDurationDays) days" : nil
            )
        }
    }

    // MARK: - Redemption callback

    /// Whether an incoming URL belongs to this app's registered callback scheme.
    ///
    /// Matches `WebBillingConfiguration.handlesCallbackURL(_:)` semantics, but
    /// reads the scheme straight off `config` so routing does not depend on
    /// checkout being configured.
    private func handlesCallbackURL(_ url: URL) -> Bool {
        url.scheme?.caseInsensitiveCompare(config.callbackScheme) == .orderedSame
    }

    /// Routed from `AppDelegate.application(_:open:)`. A redeemed link is not
    /// itself a grant — access follows `status.hasAccess`.
    ///
    /// Deliberately independent of `billing`. Redemption needs only the callback
    /// scheme: `redeem(url:)` never reads the purchase link. Gating this on
    /// `billing` silently dropped every real redemption link in any build with
    /// the URL scheme registered but `webPurchaseLink` still empty.
    func handleCallbackURL(_ url: URL) async -> RedemptionOutcome {
        // A URL can be what launched the app.
        await startup?.value

        // Checkout's success page sends the browser back here, possibly with a
        // redemption link attached.
        let returned = PurchaseReturnLink.parse(url, callbackScheme: config.callbackScheme)
        if returned != .notPurchaseReturn, packs.anyAwaitsReturn {
            packs.checkoutReturned()
            guard let id = account.state.account?.id else { return .minutesReturnedSignedOut }
            if packs.record(for: id)?.awaitsReturn == true {
                logger.info("Returned from checkout for a pack of minutes")
                if case .redemption(let redemptionURL) = returned {
                    return await confirmPack(accountID: id, redemption: redemptionURL)
                }
                return await confirmPack(accountID: id, redemption: nil)
            }
        }
        switch returned {
        case .redemption(let redemptionURL):
            logger.info("Returned from checkout with a redemption link")
            return await unlessAPackArrived {
                let outcome = await self.redeem(redemptionURL)
                // An account's purchase needs no redemption, so look for it anyway.
                if outcome == .failed || outcome == .redeemedWithoutAccess, await self.confirmSubscription() {
                    return .granted
                }
                return outcome
            }
        case .missingRedemptionLink:
            logger.info("Returned from checkout")
            return await unlessAPackArrived {
                if await self.confirmSubscription() { return .granted }
                return self.account.state.account == nil ? .returnedWhileSignedOut : .subscriptionPending
            }
        case .notPurchaseReturn:
            break
        }

        guard handlesCallbackURL(url) else { return .notForThisApp }
        return await redeem(url)
    }

    private func redeem(_ url: URL) async -> RedemptionOutcome {
        switch await gateway.redeem(url: url) {
        case .notRedemptionURL:
            logger.warning("Callback URL matched our scheme but was not a redemption link")
            return .notRedemptionLink
        case .redeemed(let status) where status.hasAccess:
            logger.info("Redemption granted premium access")
            return .granted
        case .redeemed:
            logger.warning("Link redeemed, but not for the configured entitlement")
            return .redeemedWithoutAccess
        case .failed(let reason):
            logger.error("Redemption failed: \(String(describing: reason), privacy: .public)")
            return .failed
        }
    }

    // MARK: - Plan metadata

    private func productID(for plan: SubscriptionPlan) -> String {
        switch plan {
        case .weekly: config.weeklyProductID
        case .monthly: config.monthlyProductID
        case .annual: config.annualProductID
        }
    }

    private func period(for plan: SubscriptionPlan) -> String {
        switch plan {
        case .weekly: "week"
        case .monthly: "month"
        case .annual: "year"
        }
    }
}

// MARK: - Minute packs

extension EntitlementKitPaymentGateway {
    /// Packs can be bought again and again, with or without a subscription, so
    /// nothing here depends on what the account already owns.
    func purchasePack(_ pack: MinutePack) async throws -> PurchaseResult {
        guard let signedIn = account.state.account else { throw PaymentError.signInRequired }
        guard let billing else {
            throw PaymentError.purchaseFailed("Checkout is not configured in this build.")
        }

        // The balance now, to tell when the pack has arrived.
        let status = await minutes.refresh()
        try requireStillSignedIn(as: signedIn)
        guard let status, status.available else { throw PaymentError.minutesUnavailable }

        switch WebPurchaseLinkBuilder.buildURL(
            configuration: billing, planID: pack.packageID, appUserID: signedIn.id
        ) {
        case .success(let url):
            packs.checkoutOpened(
                accountID: signedIn.id, paidSeconds: status.paidSeconds,
                hadAccess: subscriptionStatus.hasPremiumAccess)
            openURL(url)
            return .pending
        case .failure(let error):
            logger.error("Could not build checkout link: \(String(describing: error), privacy: .public)")
            throw PaymentError.purchaseFailed("Could not open checkout. Please try again.")
        }
    }

    /// Waits a little for the balance to go up, then leaves it to the
    /// background and to later refreshes. Opening checkout was never a grant.
    private func confirmPack(accountID: String, redemption: URL?) async -> RedemptionOutcome {
        guard let record = packs.record(for: accountID) else { return .minutesPending }
        // Already reported, by a refresh that got there first.
        if !record.isWaiting, redemption == nil {
            packs.checkInBackground(for: accountID)
            return .notRedemptionLink
        }

        packs.beginWaiting()
        defer { packs.endWaiting() }
        for delay in Self.confirmationDelays where packs.record(for: accountID)?.isWaiting == true {
            await pause(delay)
            guard let signedIn = account.state.account else { return .minutesReturnedSignedOut }
            guard signedIn.id == accountID else { break }
            await packs.look(for: accountID)
            if let arrived = packs.claim(accountID) { return arrived }
        }
        // The return may be for a subscription after all.
        if let redemption, !record.hadAccess, await redeem(redemption) == .granted { return .granted }
        guard record.isWaiting else { return .notRedemptionLink }
        packs.checkInBackground(for: accountID)
        return .minutesPending
    }

    /// For a return taken to be about a subscription: if a pack that was still
    /// due turns up meanwhile, that is what the customer paid for.
    private func unlessAPackArrived(
        _ subscription: () async -> RedemptionOutcome
    ) async -> RedemptionOutcome {
        let id = account.state.account?.id
        packs.beginWaiting()
        defer { packs.endWaiting() }
        let outcome = await subscription()
        guard outcome != .granted, let id else { return outcome }
        if packs.record(for: id) != nil { await packs.look(for: id) }
        return packs.claim(id) ?? outcome
    }
}
