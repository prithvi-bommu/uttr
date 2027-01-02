import SwiftUI

struct MenuBarView: View {
    let appState: AppState
    let configStore: ConfigurationStore
    var coordinator: TranscriptionCoordinator?
    var metrics: DictationMetrics?
    var permissionService: PermissionChecking?
    var paymentGateway: (any PaymentGateway)?
    var updater: UpdaterServicing?
    let navigator: SettingsNavigator
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text(statusText)
            .disabled(true)

        if let engineLine {
            Text(engineLine)
                .disabled(true)
        }

        if let latencyLine {
            Text(latencyLine)
                .disabled(true)
        }

        Text(hotkeyLabel)
            .disabled(!appState.dictationState.isIdle)

        // Contextual one-click fix when a permission blocks dictation.
        if case .blocked(let blocker) = appState.dictationState, let permissionService {
            Button("Open \(blocker.settingsPaneName) settings…") {
                switch blocker {
                case .microphone: permissionService.openMicrophoneSettings()
                case .inputMonitoring: permissionService.openInputMonitoringSettings()
                case .accessibility: permissionService.openAccessibilitySettings()
                }
            }
        }

        if let problem = paymentGateway?.minutes.currentProblem {
            let message = MinutesNotice.message(for: problem.error)
            Divider()
            Text("\(message.title): transcribing on this Mac")
            if message.offersPacks, paymentGateway?.minutes.isOffered == true {
                Button("Get More Minutes\u{2026}") {
                    openSettingsAndFocus(.subscription)
                }
            }
        }

        if let cloudItem {
            Divider()
            Button(cloudItem.title) {
                openSettingsAndFocus(.subscription)
            }
        }

        Divider()

        Button("Settings…") {
            openSettingsAndFocus()
        }

        Button("Check permissions…") {
            openSettingsAndFocus(.permissions)
        }

        Button("View privacy details…") {
            openSettingsAndFocus(.privacy)
        }

        if let updater {
            Button("Check for Updates…") {
                updater.checkForUpdates()
            }
            .disabled(!updater.canCheckForUpdates)
        }

        Button("Diagnostics…") {
            openWindow(id: "diagnostics")
            WindowFocus.focusWindow(sceneID: "diagnostics")
        }

        Divider()

        Button("Quit Uttr") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var statusText: String {
        if let failedText = appState.pasteFailedText, !failedText.isEmpty {
            return "Text copied — paste with Command-V."
        }
        return appState.dictationState.statusText
    }

    /// Engine readiness at a glance, so users don't need Settings to know
    /// whether the model is still downloading. Shown only when informative.
    private var engineLine: String? {
        guard let coordinator else { return nil }
        let local = coordinator.activeEngineID == .systemSpeech
            ? "System Speech" : "WhisperKit \(configStore.settings.whisperModel)"
        let engine = coordinator.usesCloud ? "Offline fallback (\(local))" : local
        switch coordinator.preparationState {
        case .ready:
            return nil // healthy steady state — don't add noise
        case .preparing:
            return "\(engine): downloading model…"
        case .failed:
            return "\(engine): model failed — see Settings"
        case .notPrepared:
            return "\(engine): model not downloaded"
        }
    }

    /// Redacted latency summary of the most recent successful dictation
    /// (duration and milliseconds only — never content, spec §11).
    private var latencyLine: String? {
        guard let record = metrics?.records.first(where: { $0.result == .completed }),
              let ms = record.releaseToPasteMs else { return nil }
        return String(format: "Last dictation: %.1fs → %d ms", record.audioDurationSeconds, ms)
    }

    private var cloudItem: CloudMenuItem? {
        guard let paymentGateway else { return nil }
        let minutes = paymentGateway.minutes
        let offersPacks = minutes.isOffered
            && minutes.currentProblem.map { MinutesNotice.message(for: $0.error).offersPacks } == true
        return CloudMenuItem(
            hasPlan: paymentGateway.subscriptionStatus.hasPremiumAccess,
            minutes: minutes.isShown ? minutes.status : nil, offersPacks: offersPacks)
    }

    /// Without a tab, Settings opens where it was left.
    private func openSettingsAndFocus(_ tab: SettingsView.Tab? = nil) {
        if let tab { navigator.tab = tab }
        openSettings()
        WindowFocus.focusSettingsWindow()
    }

    private var hotkeyLabel: String {
        let hotkey = configStore.settings.hotkey
        let h = Hotkey(
            keyCode: hotkey.keyCode,
            modifiers: Set(hotkey.modifiers)
        )
        return "Dictate with \(h.displayString)"
    }
}

extension PermissionBlocker {
    var settingsPaneName: String {
        switch self {
        case .microphone: "Microphone"
        case .inputMonitoring: "Input Monitoring"
        case .accessibility: "Accessibility"
        }
    }
}
