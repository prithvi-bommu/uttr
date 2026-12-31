import Foundation
import OSLog

/// Minimal HTTP seam so the key tester is unit-testable without network.
protocol HTTPRequesting: Sendable {
    /// Performs the request and returns the body plus HTTP status code.
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

struct URLSessionHTTPRequester: HTTPRequesting {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }
}

/// Validates a cloud-polish API key (and model name) with one cheap request
/// to the provider's model endpoint. Sends ONLY the key and model identifier —
/// never any transcript text.
struct PolishKeyTester: Sendable {
    private let http: HTTPRequesting
    private let logger = Logger(subsystem: "com.uttr.app", category: "polish")

    init(http: HTTPRequesting = URLSessionHTTPRequester()) {
        self.http = http
    }

    func test(
        provider: PolishProvider,
        config: ProviderConfig,
        timeoutSeconds: Int
    ) async -> PolishTestResult {
        guard let request = Self.request(
            provider: provider, config: config,
            timeout: TimeInterval(timeoutSeconds)
        ) else {
            return .unknownError("No provider selected")
        }
        return await run(request, label: provider.rawValue)
    }

    /// Key/model check for a cloud transcription provider.
    func test(
        transcriptionProvider provider: CloudTranscriptionProvider,
        config: ProviderConfig,
        timeoutSeconds: Int
    ) async -> PolishTestResult {
        guard let request = Self.request(
            transcriptionProvider: provider, config: config,
            timeout: TimeInterval(timeoutSeconds)
        ) else {
            return .unknownError("Invalid model name")
        }
        return await run(request, label: "transcription-\(provider.rawValue)")
    }

    private func run(_ request: URLRequest, label: String) async -> PolishTestResult {
        do {
            let (_, status) = try await http.send(request)
            let result = Self.result(forStatus: status)
            logger.info("Key test (\(label, privacy: .public)): HTTP \(status, privacy: .public)")
            return result
        } catch let error as URLError where error.code == .timedOut {
            return .timeout
        } catch let error as URLError where
            error.code == .notConnectedToInternet ||
            error.code == .cannotFindHost ||
            error.code == .cannotConnectToHost ||
            error.code == .networkConnectionLost {
            return .unavailable
        } catch {
            return .unknownError(error.localizedDescription)
        }
    }

    /// Pure status-code mapping, unit-testable without any I/O.
    static func result(forStatus status: Int) -> PolishTestResult {
        switch status {
        case 200...299: .success
        case 401, 403: .invalidKey
        case 404: .unsupportedModel
        case 429: .rateLimited
        case 500...599: .unavailable
        default: .unknownError("HTTP \(status)")
        }
    }

    /// Builds the provider-specific model-lookup request. Returns nil for
    /// `.none`. Pure and unit-testable.
    static func request(
        provider: PolishProvider,
        config: ProviderConfig,
        timeout: TimeInterval
    ) -> URLRequest? {
        let key = config.apiKey.trimmingCharacters(in: .whitespaces)
        let model = config.model.trimmingCharacters(in: .whitespaces)

        let url: URL
        var headers: [String: String]
        switch provider {
        case .none:
            return nil
        case .openAI:
            url = URL(string: "https://api.openai.com/v1/models/\(model)")!
            headers = ["Authorization": "Bearer \(key)"]
        case .anthropic:
            url = URL(string: "https://api.anthropic.com/v1/models/\(model)")!
            headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        case .gemini:
            guard let geminiURL = GeminiAPI.modelURL(model: model) else { return nil }
            url = geminiURL
            headers = ["x-goog-api-key": key]
        }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return request
    }
}

extension PolishKeyTester {
    /// Model-lookup request for a cloud transcription provider. OpenAI and
    /// Gemini reuse the polish checks; Meta uses `GET /v1/models/{model}`.
    static func request(
        transcriptionProvider provider: CloudTranscriptionProvider,
        config: ProviderConfig,
        timeout: TimeInterval
    ) -> URLRequest? {
        switch provider {
        case .openAI:
            return request(provider: .openAI, config: config, timeout: timeout)
        case .gemini:
            return request(provider: .gemini, config: config, timeout: timeout)
        case .meta:
            let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty,
                  model.rangeOfCharacter(from: CharacterSet(charactersIn: "/?#")) == nil,
                  let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://api.meta.ai/v1/models/\(encoded)")
            else { return nil }
            var request = URLRequest(url: url, timeoutInterval: timeout)
            request.httpMethod = "GET"
            request.setValue(
                "Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
                forHTTPHeaderField: "Authorization")
            return request
        }
    }
}

extension PolishTestResult {
    /// Human-readable outcome for the Settings UI.
    var displayText: String {
        switch self {
        case .success: "✓ Key is valid and the model is available."
        case .invalidKey: "✗ The API key was rejected. Check the key."
        case .rateLimited: "✗ Rate limited — the key works, but try again later."
        case .unavailable: "✗ Could not reach the provider. Check your connection."
        case .timeout: "✗ The request timed out."
        case .unsupportedModel: "✗ The key works, but this model name was not found."
        case .unknownError(let detail): "✗ Failed: \(detail)"
        }
    }
}
