import Foundation

/// Shared request/response plumbing for the Gemini `generateContent` REST API,
/// used by both the Gemini text polisher and the Gemini cloud transcriber.
/// The key travels in the `x-goog-api-key` header, never in the URL.
enum GeminiAPI {
    static let baseURL = "https://generativelanguage.googleapis.com/v1beta/models"

    enum RequestError: LocalizedError, Equatable {
        case invalidModel

        var errorDescription: String? {
            "The Gemini model name is not valid."
        }
    }

    /// `POST …/models/{model}:generateContent` with a JSON body.
    static func generateContentRequest(
        model: String,
        apiKey: String,
        body: [String: Any],
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard let url = modelURL(model: model, suffix: ":generateContent") else {
            throw RequestError.invalidModel
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// `…/models/{model}{suffix}`, or nil when the model name cannot form a
    /// URL path segment (empty, or containing `/`, `?`, `#`).
    static func modelURL(model: String, suffix: String = "") -> URL? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: "/?#")) == nil,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return nil }
        return URL(string: "\(baseURL)/\(encoded)\(suffix)")
    }

    /// Joins the text parts of the first candidate:
    /// `candidates[0].content.parts[*].text`.
    static func extractText(from data: Data) -> String? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let candidates = json["candidates"] as? [[String: Any]],
            let content = candidates.first?["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]]
        else { return nil }

        let text = parts.compactMap { $0["text"] as? String }.joined()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
