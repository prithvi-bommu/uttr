import Foundation
import Testing
@testable import Uttr

let minutesBase = URL(string: "https://minutes.test/functions/v1/minutes")!

let minutePacks = [
    MinutePack(packageID: "minutes_500", minutes: 500, displayPrice: "$5"),
    MinutePack(packageID: "minutes_1000", minutes: 1000, displayPrice: "$10", highlighted: true),
]

func minutesAudio(seconds: Double) -> CapturedAudio {
    CapturedAudio(samples: Array(repeating: 0.1, count: Int(seconds * 16_000)), sampleRate: 16_000)
}

/// The whole minutes stack over fakes: no Supabase, RevenueCat, server, real
/// sign-in or real settings.
@MainActor
final class MinutesHarness {
    let account = FakeAccountService()
    let billing = FakeBillingClient()
    let server = FakeMinutesServer()
    let defaults: UserDefaults = MemoryDefaults()
    let store: ConfigurationStore
    private(set) var opened: [URL] = []
    private(set) var pauses: [Duration] = []
    private(set) var announced: [MinutesError] = []
    private(set) var selectionChanges = 0
    /// Runs during each wait for a purchase to arrive.
    var duringPause: (@MainActor () async -> Void)?

    lazy var minutes = MinutesModel(
        account: account, tokens: FakeAccessTokens(account: account), packs: minutePacks,
        baseURL: minutesBase, headers: ["apikey": "publishable"], http: server)

    lazy var gateway = EntitlementKitPaymentGateway(
        pricingConfig: PricingConfig(
            webPurchaseLink: "https://pay.rev.cat/sandbox/token/",
            callbackScheme: "rc-test",
            packageIDsByPlanID: ["annual": "$rc_annual", "monthly": "$rc_monthly"],
            displayPrices: ["annual": "$39", "monthly": "$6"],
            minutePacks: minutePacks),
        account: account,
        billingClient: billing,
        minutes: minutes,
        defaults: defaults,
        openURL: { [unowned self] in opened.append($0) },
        pause: { [unowned self] in
            pauses.append($0)
            await duringPause?()
        })

    init() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("uttr-minutes-tests-\(UUID().uuidString)/config.json")
        store = ConfigurationStore(configURL: url, fileSystem: RealFileSystem())
        _ = gateway
        minutes.configStore = store
        minutes.onSelectionChanged = { [unowned self] in selectionChanges += 1 }
        minutes.announce = { [unowned self] in announced.append($0.error) }
    }

    func signIn(_ id: String = "account-1") async throws {
        account.accountID = id
        try await account.signIn(with: .apple)
        await gateway.syncAccount()
    }

    func useOwnKey() throws {
        try store.update {
            $0.transcriptionEngine = .cloud
            $0.cloudTranscription.openAI.apiKey = "sk-test-not-a-key"
        }
    }

    func dictate(seconds: Double = 2) async throws -> String {
        try await minutes.makeTranscriber().transcribeRecording(minutesAudio(seconds: seconds))
    }

    var monthly: SubscriptionProduct {
        SubscriptionProduct(
            id: "monthly", plan: .monthly, localizedPrice: "$6", localizedPeriod: "month",
            hasFreeTrial: true, trialDuration: "3 days")
    }
}

func minutesReturnLink() throws -> URL {
    try #require(URL(string: "uttr://purchase-complete"))
}
