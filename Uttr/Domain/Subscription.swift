import Foundation

enum SubscriptionStatus: Codable, Equatable, Sendable {
    case free
    case trial(expiresAt: Date)
    case subscribed(plan: SubscriptionPlan, expiresAt: Date, willRenew: Bool)
    case expired(plan: SubscriptionPlan, expiredAt: Date)
    case grace(plan: SubscriptionPlan, expiresAt: Date)
    case lifetime

    var hasPremiumAccess: Bool {
        switch self {
        case .free, .expired: false
        case .trial, .subscribed, .grace, .lifetime: true
        }
    }

    var displayName: String {
        switch self {
        case .free: "Free"
        case .trial: "Premium Trial"
        case .subscribed: "Premium"
        case .expired: "Expired"
        case .grace: "Premium (Grace Period)"
        case .lifetime: "Lifetime Premium"
        }
    }

    var expirationDate: Date? {
        switch self {
        case .trial(let date): date
        case .subscribed(_, let date, _): date
        case .expired(_, let date): date
        case .grace(_, let date): date
        case .free, .lifetime: nil
        }
    }

    /// Downgrades a cached status whose expiry has passed before granting
    /// offline premium access. Live RevenueCat statuses are authoritative.
    func resolved(asOf now: Date = Date()) -> SubscriptionStatus {
        switch self {
        case .free, .expired, .lifetime:
            return self
        case .trial(let expiresAt):
            return expiresAt > now ? self : .free
        case .subscribed(let plan, let expiresAt, _), .grace(let plan, let expiresAt):
            return expiresAt > now ? self : .expired(plan: plan, expiredAt: expiresAt)
        }
    }
}

enum SubscriptionPlan: String, Codable, Equatable, Sendable {
    case weekly
    case monthly
    case annual

    var displayName: String {
        switch self {
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .annual: "Annual"
        }
    }
}

struct SubscriptionProduct: Sendable, Identifiable {
    let id: String
    let plan: SubscriptionPlan
    let localizedPrice: String
    let localizedPeriod: String
    let hasFreeTrial: Bool
    let trialDuration: String?
}

enum PurchaseResult: Sendable {
    case success
    case cancelled
    case pending
}

/// Result of routing a custom-scheme URL to the payment gateway.
///
/// Uttr-owned rather than the billing SDK's own result type, so the domain
/// layer stays free of any provider import.
enum RedemptionOutcome: Equatable, Sendable {
    /// The URL's scheme is not this app's callback scheme. Nothing was attempted.
    case notForThisApp
    /// Our scheme, but not a redemption link — some other deep link.
    case notRedemptionLink
    /// Redeemed, and the resulting entitlement grants premium access.
    case granted
    /// Redeemed, but for an entitlement this app does not grant.
    case redeemedWithoutAccess
    /// The provider rejected the redemption.
    case failed
    /// The browser returned to Uttr after checkout, and the account does not
    /// show the subscription yet.
    case subscriptionPending
    /// The browser returned to Uttr after checkout, but nobody is signed in.
    case returnedWhileSignedOut
    /// A pack arrived. `switched` says dictation now uses minutes.
    case minutesAdded(paidSeconds: Int, switched: Bool)
    /// Back from paying for a pack that does not show yet.
    case minutesPending
    case minutesReturnedSignedOut
}

/// The link RevenueCat's checkout success page redirects to:
/// `uttr://purchase-complete?redeem_url=<redemption link>`.
///
/// Configure it in the RevenueCat dashboard as the Web Purchase Link's
/// "Redirect to a custom success page" URL. With Redemption Links enabled,
/// RevenueCat appends `redeem_url` (the same one-time link it emails), so
/// the purchase activates without the customer opening the email.
enum PurchaseReturnLink {
    static let scheme = "uttr"
    static let host = "purchase-complete"

    enum Parsed: Equatable {
        /// Not a purchase-return link.
        case notPurchaseReturn
        /// A purchase return carrying a redemption link for this app.
        case redemption(URL)
        /// A purchase return without a usable redemption link: missing, or
        /// on another scheme (never redeemed, so the return link cannot be
        /// used to feed arbitrary URLs to the redemption flow).
        case missingRedemptionLink
    }

    static func parse(_ url: URL, callbackScheme: String) -> Parsed {
        guard url.scheme?.caseInsensitiveCompare(scheme) == .orderedSame,
              url.host?.caseInsensitiveCompare(host) == .orderedSame
        else { return .notPurchaseReturn }

        guard
            let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "redeem_url" })?.value,
            let redemption = URL(string: value),
            redemption.scheme?.caseInsensitiveCompare(callbackScheme) == .orderedSame
        else { return .missingRedemptionLink }

        return .redemption(redemption)
    }
}

enum RestoreResult: Equatable, Sendable {
    case restored
    case nothingFound(UttrAccount)
}

enum PaymentError: LocalizedError, Equatable, Sendable {
    case signInRequired
    case accountChanged
    case productNotFound
    case minutesUnavailable
    case purchaseFailed(String)
    case networkError

    var errorDescription: String? {
        switch self {
        case .signInRequired: "Sign in first."
        case .accountChanged: "Your account changed. Choose a plan again."
        case .productNotFound: "The requested product could not be found."
        case .minutesUnavailable:
            "Couldn\u{2019}t reach Uttr minutes. Check your connection and try again."
        case .purchaseFailed(let reason): "Purchase failed: \(reason)"
        case .networkError: "Couldn\u{2019}t check your subscription. Check your connection and try again."
        }
    }
}
