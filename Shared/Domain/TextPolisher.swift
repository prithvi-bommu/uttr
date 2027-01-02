import Foundation

protocol TextPolisher: Sendable {
    func polish(_ transcript: String) async throws -> String
    func testConnection() async throws -> PolishTestResult
}

enum PolishTestResult: Equatable {
    case success
    case invalidKey
    case rateLimited
    case unavailable
    case timeout
    case unsupportedModel
    case unknownError(String)
}

enum CloudPolishError: LocalizedError, Equatable {
    case requestFailed(status: Int)
    case invalidResponse
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .requestFailed(let status):
            "Text polish request failed (HTTP \(status))."
        case .invalidResponse:
            "The text polish provider returned an invalid response."
        case .emptyResponse:
            "The text polish provider returned an empty response."
        }
    }
}
