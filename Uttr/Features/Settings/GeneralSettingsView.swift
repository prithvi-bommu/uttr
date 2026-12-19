import Combine
import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var store: ConfigurationStore
    let appState: AppState
    let onBeginCapture: () -> Void
    let onCancelCapture: () -> Void
    /// Applies the login-item change to the system; returns false on refusal.
    /// Nil (previews/tests) falls back to persisting the setting only.
    var onStartAtLoginChanged: ((Bool) -> Bool)? = nil
    var onPreviewIndicator: (() -> Void)?
    var updater: UpdaterServicing?
    var fnUsage: FnUsageChecking = RealFnUsageService()

    @State private var fnGlobeAction: FnGlobeAction = .unknown
    @State private var loginItemError: String?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Start Uttr at login", isOn: Binding(
                    get: { store.settings.startAtLogin },
                    set: { newValue in
                        if let onStartAtLoginChanged {
                            if onStartAtLoginChanged(newValue) {
                                loginItemError = nil
                            } else {
                                loginItemError = "macOS refused the change. Check System Settings → General → Login Items."
                            }
                        } else {
                            try? store.update { $0.startAtLogin = newValue }
                        }
                    }
                ))
                if let loginItemError {
                    Text(loginItemError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            indicatorSection

            if let updater {
                Section("Updates") {
                    Toggle("Automatically check for updates", isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }
                    ))

                    HStack {
                        Button("Check Now") {
                            updater.checkForUpdates()
                        }
                        .disabled(!updater.canCheckForUpdates)

                        Spacer()

                        Text(lastCheckText(updater.lastUpdateCheckDate))
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }
            }

            Section("Dictation Shortcut") {
                if appState.dictationState == .awaitingHotkey {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Press and hold your shortcut, then release.")
                            .fontWeight(.medium)
                            .foregroundStyle(.blue)

                        Button("Cancel") {
                            onCancelCapture()
                        }
                    }
                } else {
                    HStack {
                        Text("Current shortcut:")
                        Text(currentHotkeyDisplay)
                            .fontWeight(.medium)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary)
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                        Spacer()

                        Button("Change Shortcut…") {
                            onBeginCapture()
                        }
                        .disabled(!appState.canChangeSettings)
                    }
                }

                Picker("Recording:", selection: Binding(
                    get: { store.settings.dictationTrigger },
                    set: { newValue in try? store.update { $0.dictationTrigger = newValue } }
                )) {
                    Text("Hold to talk — release to transcribe").tag(DictationTrigger.holdToTalk)
                    Text("Tap to start, tap again to stop").tag(DictationTrigger.toggle)
                }
                .pickerStyle(.radioGroup)
                .disabled(appState.dictationState.isRecording)
                Text(
                    store.settings.dictationTrigger == .toggle
                        ? "Press your shortcut once to start and again to stop. Press Escape to cancel. "
                            + "Recording stops by itself after 10 minutes."
                        : "Recording stops by itself after 10 minutes. Press Escape to cancel."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                if showFnConflictWarning {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(
                                "Your 🌐 key is currently set to “\(fnGlobeAction.displayName)”, so macOS "
                                + "will also trigger that on every press. To dictate with the 🌐/Fn key, "
                                + "set “Press 🌐 key to” to “Do Nothing” in Keyboard settings."
                            )
                                .font(.caption)
                            Button("Open Keyboard Settings") {
                                fnUsage.openKeyboardSettings()
                            }
                        }
                    }
                    .padding(8)
                    .background(.orange.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                Text("You can also use the 🌐/Fn key alone: first set System Settings → Keyboard → “Press 🌐 key to” to “Do Nothing”, then click Change Shortcut and press and release the 🌐/Fn key. Fn cannot be combined with other keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            refreshFnAction()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )
        ) { _ in
            // Re-check after the user returns from System Settings.
            refreshFnAction()
        }
    }

    private var indicatorSection: some View {
        Section("Recording Indicator") {
            Picker("Style:", selection: Binding(
                get: { store.settings.indicatorStyle },
                set: { newValue in try? store.update { $0.indicatorStyle = newValue } }
            )) {
                Text("Classic").tag(IndicatorStyle.classic)
                Text("Waveform").tag(IndicatorStyle.waveform)
                Text("Upload").tag(IndicatorStyle.upload)
            }
            .pickerStyle(.radioGroup)
            Button("Preview") { onPreviewIndicator?() }
                .disabled(appState.dictationState != .idle)
            Text("Temporary: pick the style you like; the others will be removed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Warn when the active hotkey is bare Fn but the system will also fire
    /// its own Globe action on every press (ADR-008).
    private var showFnConflictWarning: Bool {
        let hotkey = store.settings.hotkey
        let isFnHotkey = hotkey.keyCode == Hotkey.fnGlobeKeyCode && hotkey.modifiers.isEmpty
        return isFnHotkey && fnGlobeAction != .doNothing
    }

    private func refreshFnAction() {
        fnGlobeAction = fnUsage.currentAction()
    }

    private func lastCheckText(_ date: Date?) -> String {
        guard let date else { return "Last checked: Never" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last checked: \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    private var currentHotkeyDisplay: String {
        let hotkey = store.settings.hotkey
        let h = Hotkey(
            keyCode: hotkey.keyCode,
            modifiers: Set(hotkey.modifiers)
        )
        return h.displayString
    }
}
