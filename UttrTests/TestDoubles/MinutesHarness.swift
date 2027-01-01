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
    let server: FakeMinutesServer
    let defaults: UserDefaults
    let store: ConfigurationStore
    private(set) var opened: [URL] = []
    private(set) var pauses: [Duration] = []
    private(set) var announced: [MinutesError] = []
    private(set) var selectionChanges = 0
    /// Arrivals reported outside a checkout return.
    private(set) var arrived: [RedemptionOutcome] = []
    /// Runs during each wait for a purchase to arrive.
    var duringPause: (@MainActor () async -> Void)?

    lazy var minutes = MinutesModel(
        account: account, tokens: FakeAccessTokens(account: account), packs: minutePacks,
        baseURL: minutesBase, headers: ["apikey": "publishable"], http: server, memory: defaults)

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
        openURL: { [weak self] in self?.opened.append($0) },
        // Weak: background checks can outlive the test that started them.
        pause: { [weak self] in
            self?.pauses.append($0)
            await self?.duringPause?()
        })

    /// Passing another harness's storage and server is a relaunch.
    init(defaults: UserDefaults = MemoryDefaults(), server: FakeMinutesServer = FakeMinutesServer()) {
        self.defaults = defaults
        self.server = server
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("uttr-minutes-tests-\(UUID().uuidString)/config.json")
        store = ConfigurationStore(configURL: url, fileSystem: RealFileSystem())
        gateway.packs.onArrived = { [weak self] in self?.arrived.append($0) }
        minutes.configStore = store
        minutes.onSelectionChanged = { [weak self] in self?.selectionChanges += 1 }
        minutes.announce = { [weak self] in self?.announced.append($0.error) }
    }

    func signIn(_ id: String = "account-1") async throws {
        account.accountID = id
        try await account.signIn(with: .apple)
        await gateway.syncAccount()
    }

    /// Waits for the quiet checks that follow a late pack.
    func backgroundChecks() async {
        await gateway.packs.backgroundCheck?.value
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
