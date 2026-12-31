import Foundation
import Testing
@testable import UttrMobile

@Suite("DictationReadiness")
struct DictationReadinessTests {
    @Test("Asks for Full Access before reading keys")
    func fullAccessFirst() {
        let result = DictationReadiness.evaluate(hasFullAccess: false) {
            Issue.record("Keys must not be read without Full Access")
            return APIKeys(openAI: "k")
        }
        #expect(result == .needsFullAccess)
    }

    @Test("An Anthropic key alone cannot dictate, and says so")
    func anthropicOnly() {
        let result = DictationReadiness.evaluate(keys: APIKeys(anthropic: "k"))
        #expect(result == .needsKey(hasAnthropicKey: true))
        #expect(result.message?.contains("OpenAI or Meta") == true)
    }

    @Test("Prefers OpenAI, then Meta; blank keys do not count")
    func providerOrder() {
        #expect(DictationReadiness.evaluate(keys: APIKeys(openAI: "a", meta: "b")) == .ready(.openAI))
        #expect(DictationReadiness.evaluate(keys: APIKeys(openAI: " ", meta: "b")) == .ready(.meta))
        #expect(DictationReadiness.evaluate(keys: APIKeys()) == .needsKey(hasAnthropicKey: false))
    }

    @Test("A Keychain failure is shown, not mistaken for a missing key")
    func keychainFailure() {
        let result = DictationReadiness.evaluate(hasFullAccess: true) {
            throw KeychainStore.KeychainError(status: -34018)
        }
        guard case .keychainFailed(let detail) = result else {
            Issue.record("Expected a Keychain failure, got \(result)")
            return
        }
        #expect(detail.contains("-34018"))
    }
}
