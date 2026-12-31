import Foundation

/// Something the user has to know about, in the words the keyboard shows.
enum DictationProblem: Equatable {
    // Nothing was recorded.
    case microphoneNotAllowed
    case microphoneFailed(String)
    case storageFailed(String)
    // The recording is saved and can be tried again.
    case unfinished
    case offline
    case timedOut(CloudTranscriptionProvider)
    case keyRejected(CloudTranscriptionProvider)
    case billing(CloudTranscriptionProvider)
    case limitReached(CloudTranscriptionProvider)
    case provider(CloudTranscriptionProvider, String)

    static func from(_ error: Error, provider: CloudTranscriptionProvider) -> DictationProblem {
        switch error {
        case CloudTranscriptionError.requestFailed(status: 401), CloudTranscriptionError.requestFailed(status: 403):
            .keyRejected(provider)
        case CloudTranscriptionError.requestFailed(status: 402):
            .billing(provider)
        case CloudTranscriptionError.requestFailed(status: 429):
            .limitReached(provider)
        case let error as URLError where error.code == .timedOut:
            .timedOut(provider)
        case is URLError:
            .offline
        default:
            .provider(provider, error.localizedDescription)
        }
    }

    var hasRecording: Bool {
        switch self {
        case .microphoneNotAllowed, .microphoneFailed, .storageFailed: false
        default: true
        }
    }

    var title: String {
        switch self {
        case .microphoneNotAllowed: "Allow the microphone"
        case .microphoneFailed: "The microphone didn\u{2019}t start"
        case .storageFailed: "Couldn\u{2019}t save the recording"
        case .unfinished: "You have an unfinished recording"
        case .offline: "No connection. Your recording is saved."
        case .timedOut(let provider): "\(provider.displayName) took too long"
        case .keyRejected(let provider): "\(provider.displayName) didn\u{2019}t accept your key"
        case .billing(let provider): "\(provider.displayName) needs billing set up for this key"
        case .limitReached(let provider): "\(provider.displayName) limit reached"
        case .provider(let provider, _): "\(provider.displayName) couldn\u{2019}t transcribe this"
        }
    }

    var message: String {
        switch self {
        case .microphoneNotAllowed: "Open the Uttr app and tap Allow microphone, then come back."
        case .microphoneFailed(let detail): "Another app may be using it. Tap the uttr button to try again. (\(detail))"
        case .storageFailed(let detail): detail
        case .unfinished: "It stopped before the text was inserted."
        case .offline: "Try again when you\u{2019}re back online."
        case .timedOut: "Your recording is saved."
        case .keyRejected: "Check the key in the Uttr app. Your recording is saved."
        case .billing: "Add billing on the provider\u{2019}s site. Your recording is saved."
        case .limitReached: "You may be out of credit or sending too fast. Your recording is saved."
        case .provider(_, let detail): "\(detail) Your recording is saved."
        }
    }
}
