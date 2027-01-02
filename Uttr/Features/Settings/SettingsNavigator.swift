import Observation

/// Which Settings tab is showing, so the menu can open the right one, and a way
/// to open Settings from outside SwiftUI.
@MainActor @Observable
final class SettingsNavigator {
    var tab: SettingsView.Tab = .general
    /// Goes up with each request; `MenuBarLabel`, always on screen, answers it.
    private(set) var openRequests = 0

    func openSettings() {
        openRequests += 1
    }
}
