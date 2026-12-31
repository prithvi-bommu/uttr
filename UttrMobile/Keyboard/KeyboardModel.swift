import Observation

/// State behind the keyboard's view, plus the actions the controller supplies.
@MainActor
@Observable
final class KeyboardModel {
    var readiness = DictationReadiness.needsFullAccess
    var showsGlobe = false
    var showsNumbers = false
    /// The user tapped the microphone; explain what is missing.
    var showsHelp = false

    @ObservationIgnored var insert: (String) -> Void = { _ in }
    @ObservationIgnored var deleteBackward: () -> Void = {}
    @ObservationIgnored var nextKeyboard: () -> Void = {}

    static let punctuation = [".", ",", "?", "!", "'", "-", "@"]
    static let numbers = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    var characters: [String] { showsNumbers ? Self.numbers : Self.punctuation }
}
