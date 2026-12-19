import Combine
import SwiftUI

struct OnboardingView: View {
    @State private var step: OnboardingStep = .welcome
    @State private var showSkipConfirmation = false
    @State private var micStatus: PermissionStatus = .unknown
    @State private var inputStatus: PermissionStatus = .unknown
    @State private var accessibilityStatus: PermissionStatus = .unknown
    /// Watches for a grant made in System Settings (see `watchForGrant`).
    @State private var grantWatch: Task<Void, Never>?
    let permissionService: PermissionChecking
    var hotkeyDisplay: String = "Control + Option + Space"
    let onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(30)

            Divider()

            HStack {
                if step != .welcome {
                    Button("Back") {
                        step = step.previous
                    }
                }

                Spacer()

                Button("Skip Setup") {
                    showSkipConfirmation = true
                }
                .foregroundStyle(.secondary)

                if step == .done {
                    Button("Get Started") {
                        onComplete()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Next") {
                        step = step.next
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding()
        }
        .frame(width: 520, height: 460)
        .onAppear {
            // As a Dock-less accessory app, macOS gives focus back to the
            // previous app when a permission prompt closes, and the setup
            // window sinks behind everything. While setup is open, behave
            // like a normal app (Dock icon, ⌘-Tab) so focus returns here and
            // the window is always findable. Back to menu-bar-only on close.
            NSApplication.shared.setActivationPolicy(.regular)
            bringSetupToFront()
            refreshStatuses()
        }
        .onChange(of: step) {
            stopWatchingForGrant()
            refreshStatuses()
        }
        .onDisappear {
            stopWatchingForGrant()
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            // Re-check after the user returns from System Settings (spec §9).
            refreshStatuses()
        }
        .alert("Skip Setup?", isPresented: $showSkipConfirmation) {
            Button("Skip") {
                onComplete()
            }
            Button("Continue Setup", role: .cancel) {}
        } message: {
            Text("Uttr cannot dictate until the required permissions are granted.")
        }
    }

    private func refreshStatuses() {
        micStatus = permissionService.microphoneStatus()
        inputStatus = permissionService.inputMonitoringStatus()
        accessibilityStatus = permissionService.accessibilityStatus()
    }

    /// Uttr has no Dock icon, so when a macOS permission prompt closes,
    /// macOS returns focus to the previously frontmost app and this window
    /// ends up behind everything. Bring it back.
    private func bringSetupToFront() {
        WindowFocus.focusWindow(sceneID: "onboarding")
        // macOS can hand focus back to the previous app a moment after a
        // prompt closes, undoing the first attempt; try again shortly after.
        for delay in [0.4, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                WindowFocus.focusWindow(sceneID: "onboarding")
            }
        }
    }

    /// Input Monitoring and Accessibility are granted in System Settings,
    /// which then covers this window. Check every second (cheap, local
    /// calls) and come back to the front as soon as the grant appears;
    /// never while the user is still in System Settings. Gives up after
    /// five minutes or when the step changes.
    private func watchForGrant(_ status: @escaping @MainActor () -> PermissionStatus) {
        stopWatchingForGrant()
        let initial = status()
        grantWatch = Task { @MainActor in
            for _ in 0..<300 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                if OnboardingFocus.shouldReturnToSetup(previous: initial, current: status()) {
                    refreshStatuses()
                    bringSetupToFront()
                    return
                }
            }
        }
    }

    private func stopWatchingForGrant() {
        grantWatch?.cancel()
        grantWatch = nil
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            welcomeStep
        case .microphone:
            microphoneStep
        case .inputMonitoring:
            inputMonitoringStep
        case .accessibility:
            accessibilityStep
        case .done:
            doneStep
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.blue)

            Text("Welcome to Uttr")
                .font(.title)
                .fontWeight(.bold)

            Text("Uttr is a hold-to-talk dictation app. Press and hold your shortcut to record, then release to transcribe and paste — all processed locally on your Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private var microphoneStep: some View {
        permissionStep(
            icon: "mic.fill",
            title: "Microphone Access",
            description: "Uttr needs microphone access to capture your voice while you hold the dictation shortcut. Audio is processed entirely on your Mac and never leaves your device.",
            status: micStatus,
            requestLabel: "Allow Microphone Access",
            requestAction: {
                Task { @MainActor in
                    micStatus = await permissionService.requestMicrophone()
                    // The system prompt has closed by the time this returns.
                    bringSetupToFront()
                }
            },
            action: { permissionService.openMicrophoneSettings() },
            actionLabel: "Open System Settings",
            repairLabel: "No prompt appeared? Repair & re-request",
            repairAction: {
                Task { @MainActor in
                    micStatus = await permissionService.repairMicrophone()
                    bringSetupToFront()
                }
            }
        )
    }

    private var inputMonitoringStep: some View {
        permissionStep(
            icon: "keyboard",
            title: "Input Monitoring",
            description: "Uttr needs Input Monitoring to detect your global dictation shortcut, even when other apps are focused.",
            status: inputStatus,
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
            note: PasteAccessGuidance.usesProtectionOverride()
                ? (inputStatus == .granted
                    ? "Already granted: on this version of macOS, Allow Pasting (Override System "
                        + "Protections) includes Input Monitoring. Nothing to add here."
                    : "On this version of macOS, Allow Pasting (Override System Protections) includes "
                        + "Input Monitoring. Finish that step first.")
                : "If Uttr isn't listed in the pane, drag the Uttr icon from the Finder window into the list "
                    + "(or click + and pick it). macOS may offer to quit and reopen Uttr — accept it; "
                    + "this is the last step of setup.",
            repairLabel: "No prompt and Uttr isn't listed? Repair & re-request",
            repairAction: {
                permissionService.repairInputMonitoring()
                refreshStatuses()
            }
        )
    }

    private var accessibilityStep: some View {
        if PasteAccessGuidance.usesProtectionOverride() {
            // macOS 27.3 moved apps that press keys in other apps (Uttr
            // pastes with ⌘V) from Accessibility to System & App Protection
            // Override. There is no prompt any more: the user adds the app
            // with +. The request call still lists Uttr under "Recently
            // Requested" in that sheet, so make it part of the button.
            return AnyView(permissionStep(
                icon: "hand.tap",
                title: "Allow Pasting",
                description: "Uttr types your text into other apps by pressing ⌘V for you. "
                    + "On this version of macOS that needs System & App Protection Override.",
                status: accessibilityStatus,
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
            ))
        }
        return AnyView(permissionStep(
            icon: "universal.access",
            title: "Accessibility",
            description: "Uttr needs Accessibility access to paste transcribed text into other applications using a simulated keyboard shortcut.",
            status: accessibilityStatus,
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
        ))
    }

    private var doneStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)

            Text("You're All Set")
                .font(.title)
                .fontWeight(.bold)

            Text("Your dictation shortcut is:")
                .foregroundStyle(.secondary)

            Text(hotkeyDisplay)
                .font(.title3)
                .fontWeight(.medium)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text("You can change this shortcut anytime in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func permissionStep(
        icon: String,
        title: String,
        description: String,
        status: PermissionStatus,
        requestLabel: String?,
        requestAction: @escaping () -> Void,
        action: @escaping () -> Void,
        actionLabel: String,
        guide: [String] = [],
        note: String? = nil,
        repairLabel: String? = nil,
        repairAction: (() -> Void)? = nil
    ) -> some View {
        PermissionStepView(
            icon: icon, title: title, description: description, status: status,
            requestLabel: requestLabel, requestAction: requestAction,
            action: action, actionLabel: actionLabel, guide: guide, note: note,
            repairLabel: repairLabel, repairAction: repairAction)
    }
}

enum OnboardingStep: Int, CaseIterable {
    // Input Monitoring is deliberately LAST: its system prompt offers
    // "Quit & Reopen", which restarts the app. Placing it after Microphone
    // and Accessibility means that restart happens once everything else is
    // granted — so the event tap comes up successfully on the relaunch.
    case welcome
    case microphone
    case accessibility
    case inputMonitoring
    case done

    var next: OnboardingStep {
        OnboardingStep(rawValue: rawValue + 1) ?? .done
    }

    var previous: OnboardingStep {
        OnboardingStep(rawValue: rawValue - 1) ?? .welcome
    }
}

/// When the setup window should come back to the front after the user went
/// to System Settings: only on the change to granted.
enum OnboardingFocus {
    static func shouldReturnToSetup(previous: PermissionStatus, current: PermissionStatus) -> Bool {
        previous != .granted && current == .granted
    }
}

/// macOS 27.3 moved "control other apps / press keys" from Accessibility to
/// System & App Protection Override, which has no request prompt.
enum PasteAccessGuidance {
    static func usesProtectionOverride(
        _ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Bool {
        (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    static let protectionOverrideSteps = [
        "Click Open System Settings.",
        "Click + below the list.",
        "Choose Uttr (under Recently Requested, or from Applications).",
        "Choose Override System Protections (not Choose Apps) and confirm.",
    ]
}
