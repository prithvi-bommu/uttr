import Combine
import SwiftUI

/// The setup window: first-run walkthrough, or a short "re-allow" pass when a
/// finished setup has lost a permission. Screen order lives in `SetupFlow`.
struct OnboardingView: View {
    let permissionService: PermissionChecking
    let store: ConfigurationStore
    let appState: AppState
    let coordinator: TranscriptionCoordinator
    let onBeginCapture: () -> Void
    let onCancelCapture: () -> Void
    let onComplete: () -> Void

    @State var flow: SetupFlow?
    @State var step: OnboardingStep = .welcome
    @State private var showSkipConfirmation = false
    @State var permissions = PermissionSnapshot()
    /// Watches for a grant made in System Settings (see `watchForGrant`).
    @State private var grantWatch: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            if let flow {
                Text("Step \(flow.number(of: step)) of \(flow.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }

            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 30)
                .padding(.vertical, 16)

            Divider()

            footer
        }
        .frame(width: 560, height: 620)
        .onAppear {
            // Without a Dock icon, macOS gives focus back to the previous app
            // when a permission prompt closes, and the setup window sinks
            // behind everything. While setup is open, always behave like a
            // normal app (Dock icon, ⌘-Tab) so focus returns here and the
            // window is always findable. Back to the user's choice on close.
            DockIcon.setupChanged(isOpen: true, showInDock: store.settings.showInDock)
            bringSetupToFront()
            start()
        }
        .onChange(of: step) {
            stopWatchingForGrant()
            refreshStatuses()
            saveProgress()
        }
        .onChange(of: permissions) {
            clearStaleBlock()
            store.noteMissingPermissions(permissions.missing)
        }
        .onDisappear {
            stopWatchingForGrant()
            DockIcon.setupChanged(isOpen: false, showInDock: store.settings.showInDock)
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
                finish()
            }
            Button("Continue Setup", role: .cancel) {}
        } message: {
            Text("Uttr cannot dictate until the required permissions are granted.")
        }
    }

    private var footer: some View {
        HStack {
            if let flow, flow.number(of: step) > 1 {
                Button("Back") {
                    step = flow.step(before: step)
                }
            }

            Spacer()

            if step == .done {
                Button("Get Started") {
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Skip Setup") {
                    showSkipConfirmation = true
                }
                .foregroundStyle(.secondary)

                if step == .tryIt {
                    // No default-button shortcut: Return belongs to the text box.
                    Button("Continue") { advance() }
                } else {
                    Button("Next") { advance() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
    }

    private func start() {
        refreshStatuses()
        let settings = store.settings
        let newFlow = SetupFlow(
            hasCompletedOnboarding: settings.hasCompletedOnboarding, permissions: permissions)
        flow = newFlow
        step = newFlow.startStep(saved: settings.onboardingStep, permissions: permissions)
    }

    private func finish() {
        // Only a first run can leave permissions that were never allowed.
        if flow?.mode == .firstRun {
            let incomplete = !PermissionSnapshot(permissionService).missing.isEmpty
            try? store.update { $0.setupIncomplete = incomplete }
        }
        onComplete()
    }

    /// A shortcut press while a permission was missing leaves the app
    /// "blocked"; clear that once it is allowed, where that is enough.
    private func clearStaleBlock() {
        if BlockResolution(state: appState.dictationState, permissions: permissions) == .clear {
            appState.handle(.permissionResolved)
        }
    }

    /// Allowed, but the shortcut stays dead until Uttr is reopened.
    var needsRelaunch: Bool {
        BlockResolution(state: appState.dictationState, permissions: permissions) == .needsRelaunch
    }

    private func advance() {
        guard let flow else { return }
        step = flow.step(after: step)
    }

    /// Jumps to the screen that grants `permission` (the Fix buttons).
    func fix(_ permission: SetupPermission) {
        flow?.include(permission.step)
        step = permission.step
    }

    private func saveProgress() {
        guard flow?.mode == .firstRun else { return }
        try? store.update { $0.onboardingStep = step }
    }

    func refreshStatuses() {
        permissions = PermissionSnapshot(permissionService)
    }

    /// When a macOS permission prompt closes,
    /// macOS can return focus to the previously frontmost app and this window
    /// ends up behind everything. Bring it back.
    func bringSetupToFront() {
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
    func watchForGrant(_ status: @escaping @MainActor () -> PermissionStatus) {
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
        case .reauthorize:
            reauthorizeStep
        case .microphone:
            microphoneStep
        case .accessibility:
            accessibilityStep
        case .inputMonitoring:
            inputMonitoringStep
        case .shortcut:
            ShortcutStepView(
                store: store, appState: appState,
                canCapture: permissions.inputMonitoring == .granted, needsRelaunch: needsRelaunch,
                onBeginCapture: onBeginCapture, onCancelCapture: onCancelCapture,
                onFix: { fix(.inputMonitoring) })
        case .tryIt:
            TryItStepView(
                settings: store.settings, appState: appState, coordinator: coordinator,
                missing: permissions.missing, onFix: { fix($0) })
        case .done:
            doneStep
        }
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

    /// What setup and the "missing permission" lists call each permission.
    static func title(
        for permission: SetupPermission, protectionOverride: Bool = usesProtectionOverride()
    ) -> String {
        switch permission {
        case .microphone: "Microphone Access"
        case .accessibility: protectionOverride ? "Allow Pasting" : "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }
}
