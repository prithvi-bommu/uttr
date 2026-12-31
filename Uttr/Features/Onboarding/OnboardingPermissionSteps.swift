import SwiftUI

/// The three permission screens.
extension OnboardingView {
    var microphoneStep: some View {
        PermissionStepView(
            icon: "mic.fill",
            title: PasteAccessGuidance.title(for: .microphone),
            description: "Uttr needs your microphone to hear you while you dictate. "
                + AudioPrivacy(settings: store.settings).sentence,
            status: permissions.microphone,
            requestLabel: "Allow Microphone Access",
            requestAction: {
                Task { @MainActor in
                    permissions.microphone = await permissionService.requestMicrophone()
                    // The system prompt has closed by the time this returns.
                    bringSetupToFront()
                }
            },
            action: { permissionService.openMicrophoneSettings() },
            actionLabel: "Open System Settings",
            repairLabel: "No prompt appeared? Repair & re-request",
            repairAction: {
                Task { @MainActor in
                    permissions.microphone = await permissionService.repairMicrophone()
                    bringSetupToFront()
                }
            }
        )
    }

    var inputMonitoringStep: some View {
        PermissionStepView(
            icon: "keyboard",
            title: PasteAccessGuidance.title(for: .inputMonitoring),
            description: "Uttr needs Input Monitoring to notice your dictation shortcut while you use other apps.",
            status: permissions.inputMonitoring,
            requestLabel: "Request Access",
            requestAction: {
                permissionService.requestInputMonitoring()
                refreshStatuses()
                watchForGrant { permissionService.inputMonitoringStatus() }
            },
            action: {
                permissionService.openInputMonitoringSettings()
                permissionService.revealAppForManualAdd()
                watchForGrant { permissionService.inputMonitoringStatus() }
            },
            actionLabel: "Open Settings + Show App",
            note: inputMonitoringNote,
            repairLabel: "No prompt and Uttr isn't listed? Repair & re-request",
            repairAction: {
                permissionService.repairInputMonitoring()
                refreshStatuses()
            }
        )
    }

    private var inputMonitoringNote: String {
        guard PasteAccessGuidance.usesProtectionOverride() else {
            return "If Uttr isn't listed, drag the Uttr icon from the Finder window into the list "
                + "(or click + and pick it). macOS may offer to quit and reopen Uttr. Accept it: "
                + "setup continues where you left off."
        }
        return permissions.inputMonitoring == .granted
            ? "Already granted: on this version of macOS, Allow Pasting (Override System "
                + "Protections) includes Input Monitoring. Nothing to add here."
            : "On this version of macOS, Allow Pasting (Override System Protections) includes "
                + "Input Monitoring. Finish that step first."
    }

    @ViewBuilder
    var accessibilityStep: some View {
        if PasteAccessGuidance.usesProtectionOverride() {
            // macOS 27.3 moved apps that press keys in other apps (Uttr
            // pastes with ⌘V) from Accessibility to System & App Protection
            // Override. There is no prompt any more: the user adds the app
            // with +. The request call still lists Uttr under "Recently
            // Requested" in that sheet, so make it part of the button.
            PermissionStepView(
                icon: "hand.tap",
                title: PasteAccessGuidance.title(for: .accessibility),
                description: "Uttr types your text into other apps by pressing ⌘V for you. "
                    + "On this version of macOS that needs System & App Protection Override.",
                status: permissions.accessibility,
                requestLabel: nil,
                requestAction: {},
                action: {
                    permissionService.requestAccessibility()
                    permissionService.openAccessibilitySettings()
                    watchForGrant { permissionService.accessibilityStatus() }
                },
                actionLabel: "Open System Settings",
                guide: PasteAccessGuidance.protectionOverrideSteps,
                note: "If Uttr doesn\u{2019}t show Granted after a few seconds, quit and reopen Uttr."
            )
        } else {
            PermissionStepView(
                icon: "universal.access",
                title: PasteAccessGuidance.title(for: .accessibility),
                description: "Uttr needs Accessibility to paste your words into other apps by pressing ⌘V for you.",
                status: permissions.accessibility,
                requestLabel: "Request Access",
                requestAction: {
                    permissionService.requestAccessibility()
                    refreshStatuses()
                    watchForGrant { permissionService.accessibilityStatus() }
                },
                action: {
                    permissionService.openAccessibilitySettings()
                    watchForGrant { permissionService.accessibilityStatus() }
                },
                actionLabel: "Open System Settings",
                note: "After granting, quit and reopen Uttr for the change to take effect."
            )
        }
    }
}
