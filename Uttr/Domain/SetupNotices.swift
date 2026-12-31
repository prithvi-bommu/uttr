import Foundation

/// What to do about a "blocked" app state once macOS is asked again.
enum BlockResolution: Equatable, Sendable {
    /// Still not allowed: leave the warning up.
    case keep
    /// Allowed now, and Uttr can use it straight away.
    case clear
    /// Input Monitoring is allowed but the key listener is not running yet.
    /// Only the listener starting (or a relaunch) may clear this.
    case needsRelaunch

    init(blocker: PermissionBlocker, permissions: PermissionSnapshot) {
        let permission: SetupPermission = switch blocker {
        case .microphone: .microphone
        case .accessibility: .accessibility
        case .inputMonitoring: .inputMonitoring
        }
        if permissions.status(of: permission) != .granted {
            self = .keep
        } else {
            self = permission == .inputMonitoring ? .needsRelaunch : .clear
        }
    }

    init?(state: DictationState, permissions: PermissionSnapshot) {
        guard case .blocked(let blocker) = state else { return nil }
        self.init(blocker: blocker, permissions: permissions)
    }

    static func relaunchMessage(setupReturns: Bool) -> String {
        "One last thing: quit and reopen Uttr so your shortcut starts working."
            + (setupReturns ? " Setup returns here." : "")
    }
}

/// Opening screen for a returning visit.
struct ReauthorizeText: Equatable, Sendable {
    let title: String
    let detail: String

    /// - Parameter setupIncomplete: setup was left with permissions never
    ///   allowed, so nothing is being asked for a second time.
    init(setupIncomplete: Bool) {
        if setupIncomplete {
            title = "Uttr still needs your permission"
            detail = "Only these need your attention:"
        } else {
            title = "macOS needs you to re-allow Uttr"
            detail = "This can happen after an update. Only these need your attention:"
        }
    }
}
