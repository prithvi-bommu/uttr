import Combine
import EntitlementKitCore
import EntitlementKitRevenueCat
import Foundation
import RevenueCat

/// The billing calls Uttr Pro needs, so its rules can be tested without
/// RevenueCat or Apple.
@MainActor
protocol ProBilling: AnyObject {
    var status: EntitlementStatus { get }
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> { get }
    /// Who this iPhone is billed as: an account ID, or an anonymous one.
    var appUserID: String { get }
    func configure() async
    /// Returns `false`, changing nothing, when the switch failed.
    func adopt(appUserID: String) async -> Bool
    func logOut() async
    @discardableResult func refresh() async -> Bool
    func plans() async throws -> [ProPlan]
    func purchase(_ plan: ProPlan) async throws -> ProPurchase
    /// May ask for the Apple Account password, so only when the user asks.
    func restore() async throws
    /// Gives this iPhone's App Store purchases to the current customer, silently.
    func claimPurchases() async throws
    func isFromAppStore() async -> Bool
}

struct ProPlan: Identifiable, Equatable, Sendable {
    enum Length: CaseIterable, Sendable { case annual, monthly, weekly }

    let length: Length
    /// What Apple will charge, in the customer's currency.
    let price: String
    var pricePerMonth: String?

    var id: Length { length }

    var name: String {
        switch length {
        case .annual: "Annual"
        case .monthly: "Monthly"
        case .weekly: "Weekly"
        }
    }

    var priceAndPeriod: String {
        switch length {
        case .annual: "\(price) a year"
        case .monthly: "\(price) a month"
        case .weekly: "\(price) a week"
        }
    }
}

enum ProPurchase: Sendable {
    case bought
    case cancelled
    /// Apple is waiting for someone, such as a parent, to approve it.
    case pending
}

enum ProError: LocalizedError {
    case offline
    case plansUnavailable
    case purchaseFailed

    var errorDescription: String? {
        switch self {
        case .offline: "Couldn\u{2019}t check your subscription. Check your connection and try again."
        case .plansUnavailable: "The App Store isn\u{2019}t showing any plans right now. Try again later."
        case .purchaseFailed: "The App Store couldn\u{2019}t complete this. Try again in a moment."
        }
    }
}

/// The only file that uses RevenueCat.
@MainActor
final class RevenueCatBilling: ProBilling {
    /// RevenueCat's public key for the iPhone app (`appl_…`). It is not a
    /// secret. While it is empty, Uttr Pro stays out of the app.
    static let apiKey = "appl_MvIDuTTaLUqjanpJNKBFjivzHQb"
    private static let entitlementID = "uttr_pro"

    private let gateway: RevenueCatEntitlementGateway

    init(apiKey: String) {
        gateway = RevenueCatEntitlementGateway(
            apiKey: apiKey,
            entitlementID: Self.entitlementID,
            identity: UserDefaultsInstallationIdentity(key: "com.uttr.billing.installationID"),
            statusStore: UserDefaultsEntitlementStatusStore(key: "com.uttr.billing.status"))
    }

    var status: EntitlementStatus { gateway.status }
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> { gateway.$status.eraseToAnyPublisher() }
    var appUserID: String { gateway.appUserID }

    func configure() async {
        Purchases.logLevel = .error
        await gateway.configure()
    }

    func adopt(appUserID: String) async -> Bool {
        if case .loggedIn = await gateway.logIn(appUserID: appUserID) { true } else { false }
    }

    func logOut() async { await gateway.logOut() }

    func refresh() async -> Bool { await gateway.refresh() }

    func plans() async throws -> [ProPlan] {
        let offering = try await currentOffering()
        return ProPlan.Length.allCases.compactMap { length in
            guard let product = offering.package(for: length)?.storeProduct else { return nil }
            return ProPlan(
                length: length, price: product.localizedPriceString,
                pricePerMonth: length == .annual ? product.localizedPricePerMonth : nil)
        }
    }

    func purchase(_ plan: ProPlan) async throws -> ProPurchase {
        guard let package = try await currentOffering().package(for: plan.length) else {
            throw ProError.plansUnavailable
        }
        do {
            return try await Purchases.shared.purchase(package: package).userCancelled ? .cancelled : .bought
        } catch ErrorCode.purchaseCancelledError {
            return .cancelled
        } catch ErrorCode.paymentPendingError {
            return .pending
        } catch {
            throw Self.readable(error)
        }
    }

    func restore() async throws {
        do { _ = try await Purchases.shared.restorePurchases() } catch { throw Self.readable(error) }
    }

    func claimPurchases() async throws {
        _ = try await Purchases.shared.syncPurchases()
    }

    func isFromAppStore() async -> Bool {
        guard Purchases.isConfigured, let info = try? await Purchases.shared.customerInfo() else { return false }
        return info.entitlements[Self.entitlementID]?.store == .appStore
    }

    private func currentOffering() async throws -> Offering {
        guard Purchases.isConfigured, let offering = try? await Purchases.shared.offerings().current else {
            throw ProError.plansUnavailable
        }
        return offering
    }

    private static func readable(_ error: any Error) -> ProError {
        switch error {
        case ErrorCode.networkError, ErrorCode.offlineConnectionError: .offline
        default: .purchaseFailed
        }
    }
}

private extension Offering {
    func package(for length: ProPlan.Length) -> Package? {
        switch length {
        case .annual: annual
        case .monthly: monthly
        case .weekly: weekly
        }
    }
}
