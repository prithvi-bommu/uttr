import Foundation
import Testing
@testable import UttrMobile

@Suite("DictationSetup")
struct DictationSetupTests {
    private let settings = DictationSettings(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)"))

    private func readiness(_ keys: APIKeys) -> DictationReadiness {
        DictationSetup.load(hasFullAccess: true, settings: settings, loadKeys: { keys }).readiness
    }

    @Test("Asks for Full Access before reading keys")
    func fullAccessFirst() {
        let setup = DictationSetup.load(hasFullAccess: false, settings: settings) {
            Issue.record("Keys must not be read without Full Access")
            return APIKeys(openAI: "k")
        }
        #expect(setup.readiness == .needsFullAccess)
        #expect(setup.config == nil)
    }

    @Test("An Anthropic key alone cannot dictate, and says so")
    func anthropicOnly() {
        let result = readiness(APIKeys(anthropic: "k"))
        #expect(result == .needsKey(hasAnthropicKey: true))
        #expect(result.message?.contains("OpenAI or Meta") == true)
        #expect(readiness(APIKeys(openAI: " ")) == .needsKey(hasAnthropicKey: false))
    }

    @Test("Nothing can be sent before the user agrees, and a new provider asks again")
    func consent() {
        let both = APIKeys(openAI: "a", meta: "b")
        let before = DictationSetup.load(hasFullAccess: true, settings: settings, loadKeys: { both })
        #expect(before.readiness == .needsConsent(.openAI))
        #expect(before.config == nil)
        settings.consentedProvider = .openAI
        #expect(readiness(both) == .ready(.openAI))
        settings.preferredProvider = .meta
        #expect(readiness(both) == .needsConsent(.meta))
    }

    @Test("Falls back to the provider that has a key, and passes settings on")
    func config() {
        settings.preferredProvider = .openAI
        settings.consentedProvider = .meta
        settings.liveStreaming = false
        let setup = DictationSetup.load(hasFullAccess: true, settings: settings, loadKeys: { APIKeys(meta: "b") })
        #expect(setup.readiness == .ready(.meta))
        #expect(setup.config?.activeProviderConfig.apiKey == "b")
        #expect(setup.config?.streaming == false)
    }

    @Test("Cleanup and finishing on a pause are off until chosen")
    func optionalFeatures() {
        settings.consentedProvider = .openAI
        let keys = APIKeys(openAI: "a", anthropic: "b")
        let before = DictationSetup.load(hasFullAccess: true, settings: settings, loadKeys: { keys })
        #expect(before.cleanup == nil)
        #expect(!before.finishOnPause)
        settings.cleanupProvider = .anthropic
        settings.finishOnPause = true
        let after = DictationSetup.load(hasFullAccess: true, settings: settings, loadKeys: { keys })
        #expect(after.cleanup == TextCleanup(provider: .anthropic, keys: keys))
        #expect(after.finishOnPause)
        // Text never goes to a provider the user did not pick.
        let missing = DictationSetup.load(
            hasFullAccess: true, settings: settings, loadKeys: { APIKeys(openAI: "a") })
        #expect(missing.cleanup?.provider == .anthropic)
        #expect(missing.cleanup?.polisher() == nil)
    }

    @Test("A Keychain failure is shown, not mistaken for a missing key")
    func keychainFailure() {
        let setup = DictationSetup.load(hasFullAccess: true, settings: settings) {
            throw KeychainStore.KeychainError(status: -34018)
        }
        guard case .keychainFailed(let detail) = setup.readiness else {
            Issue.record("Expected a Keychain failure, got \(setup.readiness)")
            return
        }
        #expect(detail.contains("-34018"))
    }
}
