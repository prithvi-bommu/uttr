import Combine
import EntitlementKitCore
import EntitlementKitRevenueCat
import Foundation
@testable import Uttr

/// Stands in for RevenueCat: each customer ID has its own entitlement.
@MainActor
final class FakeBillingClient: BillingClient {
    private let subject = CurrentValueSubject<EntitlementStatus, Never>(.free)
    var status: EntitlementStatus { subject.value }
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> { subject.eraseToAnyPublisher() }
    private(set) var appUserID = "install"

    var entitlements: [String: EntitlementStatus] = [:]
    var isOffline = false
    /// Refreshes left before a new purchase shows up.
    var refreshesUntilPurchaseAppears: Int?
    var refreshFails = false
    /// Runs while a refresh is under way.
    var duringRefresh: (@MainActor () async -> Void)?
    var redemption: RedemptionResult = .notRedemptionURL
    private(set) var logOutCount = 0
    private(set) var adoptCount = 0
    /// Makes `adopt` wait for `release()`.
    var holdsAdopt = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// As in the real client, a newer request supersedes an older one.
    private var generation = 0

    static let pro = EntitlementStatus.subscribed(
        planID: "annual", expiresAt: Date(timeIntervalSince1970: 4_000_000_000), willRenew: true)

    /// As restored from disk at launch.
    func seed(appUserID: String, status: EntitlementStatus) {
        self.appUserID = appUserID
        subject.value = status
    }

    func configure() async {}

    func release() {
        holdsAdopt = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func adopt(appUserID: String) async -> Bool {
        adoptCount += 1
        generation += 1
        let requested = generation
        if holdsAdopt {
            await withCheckedContinuation { waiting.append($0) }
        }
        guard !isOffline, requested == generation else { return false }
        self.appUserID = appUserID
        subject.value = entitlements[appUserID] ?? .free
        return true
    }

    func logOut() async {
        logOutCount += 1
        generation += 1
        appUserID = "$RCAnonymousID:\(logOutCount)"
        subject.value = .free
    }

    func refresh() async -> Bool {
        await duringRefresh?()
        guard !isOffline, !refreshFails else { return false }
        if let left = refreshesUntilPurchaseAppears {
            if left <= 1 { entitlements[appUserID] = Self.pro }
            refreshesUntilPurchaseAppears = left - 1
        }
        subject.value = entitlements[appUserID] ?? .free
        return true
    }

    func redeem(url: URL) async -> RedemptionResult { redemption }

    var managementLink: URL?
    func managementURL() async -> URL? { managementLink }
}
