import Foundation
import Testing
@testable import UttrMobile

@Suite("KeychainStore", .serialized)
struct KeychainStoreTests {
    /// Own service and group, so tests never touch a real key.
    private let store = KeychainStore(service: "com.uttr.tests.\(UUID().uuidString)", accessGroup: nil)

    @Test("Saves trimmed, replaces and removes a key")
    func roundTrip() throws {
        defer { try? store.setKey("", for: .openAI) }
        #expect(try store.key(for: .openAI).isEmpty)
        try store.setKey("  first\n", for: .openAI)
        #expect(try store.key(for: .openAI) == "first")
        try store.setKey("second", for: .openAI)
        #expect(try store.key(for: .openAI) == "second")
        try store.setKey(" ", for: .openAI)
        #expect(try store.key(for: .openAI).isEmpty)
        try store.setKey("", for: .openAI)
    }

    @Test("Keeps providers apart")
    func providersAreSeparate() throws {
        defer { for provider in APIKeyProvider.mobile { try? store.setKey("", for: provider) } }
        try store.setKey("a", for: .meta)
        try store.setKey("b", for: .anthropic)
        let keys = try store.allKeys()
        #expect(keys == APIKeys(openAI: "", anthropic: "b", gemini: "", meta: "a"))
    }
}
