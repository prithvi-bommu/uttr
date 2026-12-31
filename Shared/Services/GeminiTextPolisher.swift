import Foundation

/// Gemini transcript cleanup using `generateContent`. Only the final
/// transcript text is sent; audio and app metadata never leave the device.
struct GeminiTextPolisher: TextPolisher {
    let config: ProviderConfig
    let timeout: TimeInterval
    var http: HTTPRequesting = URLSessionHTTPRequester()

    func polish(_ transcript: String) async throws -> String {
        let request = try GeminiAPI.generateContentRequest(
            model: config.model,
            apiKey: config.apiKey,
            body: [
                "system_instruction": ["parts": [["text": Self.systemPrompt]]],
                "contents": [["role": "user", "parts": [["text": transcript]]]],
            ],
            timeout: timeout)

        let (data, status) = try await http.send(request)
        guard (200...299).contains(status) else {
            throw CloudPolishError.requestFailed(status: status)
        }
        return try Self.extractText(from: data)
    }

    func testConnection() async throws -> PolishTestResult {
        await PolishKeyTester(http: http).test(
            provider: .gemini, config: config, timeoutSeconds: Int(timeout))
    }

    static func extractText(from data: Data) throws -> String {
        guard let text = GeminiAPI.extractText(from: data) else {
            throw CloudPolishError.invalidResponse
        }
        guard !text.isEmpty else { throw CloudPolishError.emptyResponse }
        return text
    }

    private static let systemPrompt = """
    Clean up this dictated transcript. Preserve its meaning and tone, remove \
    obvious filler or repetition, and fix punctuation and capitalization. \
    Return only the cleaned transcript with no explanation or markdown.
    """
}
