import Observation

/// Which Settings tab is showing, so the menu can open the right one.
@MainActor @Observable
final class SettingsNavigator {
    var tab: SettingsView.Tab = .general
}
