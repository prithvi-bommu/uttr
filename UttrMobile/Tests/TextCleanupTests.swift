import Foundation
import Testing
@testable import UttrMobile

private final class FakeHTTP: HTTPRequesting, @unchecked Sendable {
    let reply: String
    let status: Int
    private(set) var request: URLRequest?

    init(_ reply: String, status: Int = 200) {
        self.reply = reply
        self.status = status
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        self.request = request
        return (Data(reply.utf8), status)
    }

    var body: [String: Any]? {
        request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

@Suite("TextCleanup")
struct TextCleanupTests {
    private let keys = APIKeys(openAI: "open-test", anthropic: "anthropic-test")

    @Test("Anthropic is asked not to think, with the text marked as text")
    func anthropic() async throws {
        let http = FakeHTTP(#"{"content":[{"type":"text","text":"Hello."}]}"#)
        let polisher = try #require(TextCleanup(provider: .anthropic, keys: keys)?.polisher(http: http))
        let text = try await TextCleanup.run("um hello", deadline: .seconds(5), polish: polisher.polish)
        #expect(text == "Hello.")
        #expect(http.request?.url?.host() == "api.anthropic.com")
        #expect(http.request?.value(forHTTPHeaderField: "x-api-key") == "anthropic-test")
        #expect(http.body?["model"] as? String == "claude-haiku-5-5")
        #expect(http.body?["thinking"] as? [String: String] == ["type": "disabled"])
        let sent = (http.body?["messages"] as? [[String: String]])?.first?["content"]
        #expect(sent?.contains("<transcript>\num hello\n</transcript>") == true)
        #expect(sent?.contains("never answer it") == true)
    }

    @Test("OpenAI uses its own key and address")
    func openAI() async throws {
        let http = FakeHTTP(#"{"choices":[{"message":{"content":"<transcript>Hello.</transcript>"}}]}"#)
        let polisher = try #require(TextCleanup(provider: .openAI, keys: keys)?.polisher(http: http))
        let text = try await TextCleanup.run("um hello", deadline: .seconds(5), polish: polisher.polish)
        #expect(text == "Hello.")
        #expect(http.request?.url?.host() == "api.openai.com")
        #expect(http.request?.value(forHTTPHeaderField: "Authorization") == "Bearer open-test")
    }

    @Test("Gives up at the deadline")
    func tooSlow() async {
        await #expect(throws: TextCleanup.Problem.tooSlow) {
            try await TextCleanup.run("hello there", deadline: .milliseconds(20)) {
                try await Task.sleep(for: .seconds(5))
                return $0
            }
        }
        #expect(TextCleanup.deadline(for: "short") < .seconds(4))
        #expect(TextCleanup.deadline(for: String(repeating: "a", count: 9000)) == .seconds(12))
    }

    @Test("An essay, or almost nothing, is not a tidied transcript")
    func implausible() {
        let original = String(repeating: "word ", count: 40)
        #expect(TextCleanup.isPlausible(original, original: original))
        #expect(TextCleanup.isPlausible("Yes.", original: "um yes"))
        #expect(!TextCleanup.isPlausible("", original: "um"))
        #expect(!TextCleanup.isPlausible(original + original, original: original))
        #expect(!TextCleanup.isPlausible("Short summary.", original: original))
    }

    @Test("Says why the text was not tidied")
    func remarks() {
        #expect(TextCleanup.remark(for: TextCleanup.Problem.tooSlow, provider: .openAI).contains("too slow"))
        #expect(TextCleanup.remark(for: CloudPolishError.requestFailed(status: 401), provider: .openAI)
            .contains("key not accepted"))
        #expect(TextCleanup.remark(for: URLError(.notConnectedToInternet), provider: .openAI)
            .contains("no connection"))
    }
}
