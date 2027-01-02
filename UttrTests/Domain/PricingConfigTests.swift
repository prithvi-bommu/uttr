import Foundation
import Testing
@testable import Uttr

@Suite("PricingConfig")
struct PricingConfigTests {

    @Test("default config has expected product IDs")
    func defaultProductIDs() {
        let config = PricingConfig()
        #expect(config.weeklyProductID == "weekly")
        #expect(config.monthlyProductID == "monthly")
        #expect(config.annualProductID == "annual")
    }

    @Test("neither the defaults nor the bundled config offer a trial")
    func defaultTrialDuration() {
        #expect(PricingConfig().trialDurationDays == 0)
        #expect(PricingConfigLoader.load().trialDurationDays == 0)
    }

    @Test("config decodes from JSON")
    func decodesFromJSON() throws {
        let json = """
        {
            "revenueCatAPIKey": "test_abc123",
            "weeklyProductID": "weekly",
            "monthlyProductID": "monthly",
            "annualProductID": "annual",
            "trialDurationDays": 7,
            "entitlementID": "Pro"
        }
        """
        let config = try JSONDecoder().decode(PricingConfig.self, from: Data(json.utf8))
        #expect(config.revenueCatAPIKey == "test_abc123")
        #expect(config.weeklyProductID == "weekly")
        #expect(config.trialDurationDays == 7)
        #expect(config.entitlementID == "Pro")
    }

    @Test("config round-trips through JSON")
    func roundTrip() throws {
        var config = PricingConfig()
        config.revenueCatAPIKey = "appl_xyz"
        config.entitlementID = "Premium"
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(PricingConfig.self, from: data)
        #expect(decoded.revenueCatAPIKey == config.revenueCatAPIKey)
        #expect(decoded.entitlementID == config.entitlementID)
        #expect(decoded.weeklyProductID == config.weeklyProductID)
    }

    @Test("bundled PricingConfig.json loads successfully")
    func bundledConfigLoads() {
        let config = PricingConfigLoader.load()
        #expect(!config.revenueCatAPIKey.isEmpty)
        #expect(!config.entitlementID.isEmpty)
    }

    /// RevenueCat Web Billing reports the Stripe price ID as the product
    /// identifier. With the old "weekly"/"monthly"/"annual" values every plan
    /// fell back to Monthly in Settings → Subscription.
    @Test("bundled config maps each Stripe price ID to its own plan")
    func bundledPriceIDsMapToPlans() {
        let config = PricingConfigLoader.load()
        let mapper = SubscriptionStatusMapper(config: config)
        let ids = [config.weeklyProductID, config.monthlyProductID, config.annualProductID]

        #expect(ids.allSatisfy { $0.hasPrefix("price_") })
        #expect(Set(ids).count == 3)
        #expect(mapper.plan(for: config.weeklyProductID) == .weekly)
        #expect(mapper.plan(for: config.monthlyProductID) == .monthly)
        #expect(mapper.plan(for: config.annualProductID) == .annual)
    }

    @Test("bundled config takes real payments, not test ones")
    func bundledConfigIsLive() {
        let config = PricingConfigLoader.load()
        #expect(config.revenueCatAPIKey.hasPrefix("strp_"))
        #expect(!config.revenueCatAPIKey.contains("_sb_"))
        #expect(!config.webPurchaseLink.contains("/sandbox/"))
        #expect(!config.customerPortalLink.contains("/test_"))
    }

    /// Checkout ignores package object IDs (`pkg…`) and asks for the plan again.
    @Test("bundled config opens each plan's own checkout")
    func bundledPackageIdentifiers() {
        #expect(PricingConfigLoader.load().packageIDsByPlanID == [
            "weekly": "$rc_weekly", "monthly": "$rc_monthly", "annual": "$rc_annual"
        ])
    }

    @Test("missing JSON values retain safe defaults")
    func missingValuesUseDefaults() {
        let config = PricingConfigLoader.load(data: Data("{}".utf8))
        #expect(config.entitlementID == "uttr_pro")
        #expect(config.monthlyProductID == "monthly")
        #expect(config.trialDurationDays == 0)
    }

    @Test("malformed JSON falls back without throwing")
    func malformedJSONFallsBack() {
        let config = PricingConfigLoader.load(data: Data("not json".utf8))
        #expect(config.revenueCatAPIKey.isEmpty)
        #expect(config.entitlementID == "uttr_pro")
    }
}
