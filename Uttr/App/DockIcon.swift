import AppKit

/// Whether Uttr shows in the Dock and ⌘-Tab. `LSUIElement` stays on in
/// Info.plist, so that someone who hides the icon never sees it flash at launch.
@MainActor
enum DockIcon {
    private static var isSettingUp = false

    /// Setup always shows it, so that its window can be found again after a
    /// permission prompt.
    static func policy(showInDock: Bool, isSettingUp: Bool) -> NSApplication.ActivationPolicy {
        showInDock || isSettingUp ? .regular : .accessory
    }

    static func apply(showInDock: Bool) {
        let policy = policy(showInDock: showInDock, isSettingUp: isSettingUp)
        guard NSApplication.shared.activationPolicy() != policy else { return }
        NSApplication.shared.setActivationPolicy(policy)
    }

    static func setupChanged(isOpen: Bool, showInDock: Bool) {
        isSettingUp = isOpen
        apply(showInDock: showInDock)
    }
}
