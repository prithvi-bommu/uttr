import Foundation
import Testing
@testable import Uttr

@Suite("PurchaseReturnLink")
struct PurchaseReturnLinkTests {
    private let scheme = "rc-test"

    private func parse(_ string: String) throws -> PurchaseReturnLink.Parsed {
        PurchaseReturnLink.parse(try #require(URL(string: string)), callbackScheme: scheme)
    }

    @Test("extracts an encoded redemption link")
    func encoded() throws {
        let parsed = try parse(
            "uttr://purchase-complete?app_user_id=abc&redeem_url="
                + "rc-test%3A%2F%2Fredeem_web_purchase%3Fredemption_token%3Dxyz789")
        #expect(parsed == .redemption(try #require(
            URL(string: "rc-test://redeem_web_purchase?redemption_token=xyz789"))))
    }

    @Test("extracts an unencoded redemption link, as RevenueCat's docs show it")
    func unencoded() throws {
        let parsed = try parse(
            "uttr://purchase-complete?redeem_url=rc-test://redeem_web_purchase?redemption_token=xyz789")
        #expect(parsed == .redemption(try #require(
            URL(string: "rc-test://redeem_web_purchase?redemption_token=xyz789"))))
    }

    @Test("a return without redeem_url is reported, not ignored")
    func missing() throws {
        #expect(try parse("uttr://purchase-complete") == .missingRedemptionLink)
        #expect(try parse("uttr://purchase-complete?app_user_id=abc") == .missingRedemptionLink)
    }

    @Test("a redeem_url on another scheme is never redeemed")
    func foreignScheme() throws {
        #expect(try parse("uttr://purchase-complete?redeem_url=https://evil.example/x") == .missingRedemptionLink)
        #expect(try parse("uttr://purchase-complete?redeem_url=rc-other://redeem_web_purchase?t=1")
            == .missingRedemptionLink)
    }

    @Test("other links are not purchase returns")
    func otherLinks() throws {
        #expect(try parse("uttr://something-else?redeem_url=rc-test://x") == .notPurchaseReturn)
        #expect(try parse("rc-test://redeem_web_purchase?redemption_token=1") == .notPurchaseReturn)
        #expect(try parse("https://example.com/purchase-complete") == .notPurchaseReturn)
        #expect(try parse("UTTR://PURCHASE-COMPLETE") == .missingRedemptionLink)
    }
}

@Suite("Purchase return routing")
struct PurchaseReturnRoutingTests {
    @MainActor
    private func makeGateway() -> EntitlementKitPaymentGateway {
        EntitlementKitPaymentGateway(
            pricingConfig: PricingConfig(callbackScheme: "rc-test"), account: FakeAccountService(),
            defaults: MemoryDefaults())
    }

    @Test("a checkout return reaches redemption with the embedded link")
    @MainActor
    func returnReachesRedemption() async throws {
        let gateway = makeGateway()
        // Embedded link is on our scheme but not a redemption host, so
        // redemption returns before touching the RevenueCat SDK.
        let url = try #require(URL(string: "uttr://purchase-complete?redeem_url=rc-test://some-other-deep-link"))

        #expect(await gateway.handleCallbackURL(url) == .notRedemptionLink)
    }

    @Test("a signed-out checkout return without a link asks for sign-in")
    @MainActor
    func returnWithoutLink() async throws {
        let gateway = makeGateway()
        let url = try #require(URL(string: "uttr://purchase-complete"))

        #expect(await gateway.handleCallbackURL(url) == .returnedWhileSignedOut)
    }

    @Test("a sign-in callback that reaches the app delegate is left alone")
    @MainActor
    func signInCallbackIgnored() async throws {
        let gateway = makeGateway()
        let url = try #require(URL(string: "uttr://auth-callback?code=abc"))

        #expect(await gateway.handleCallbackURL(url) == .notForThisApp)
    }
}

@Suite("PurchaseFeedback")
struct PurchaseFeedbackTests {
    @Test("unrelated links stay silent")
    func silent() {
        #expect(PurchaseFeedback.message(for: .notForThisApp) == nil)
        #expect(PurchaseFeedback.message(for: .notRedemptionLink) == nil)
    }

    @Test("success, failure and missing-link outcomes each tell the customer what happened")
    func messages() throws {
        let granted = try #require(PurchaseFeedback.message(for: .granted))
        #expect(granted.title == "Uttr Pro is active")
        #expect(!granted.isError)

        let failed = try #require(PurchaseFeedback.message(for: .failed))
        #expect(failed.isError)
        #expect(failed.body.contains("email"))

        #expect(try #require(PurchaseFeedback.message(for: .redeemedWithoutAccess)).isError)
        #expect(try #require(PurchaseFeedback.message(for: .subscriptionPending)).body.contains("Restore"))
        #expect(try #require(PurchaseFeedback.message(for: .returnedWhileSignedOut)).body.contains("Sign in"))
    }
}
