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

            Section("Dock") {
                Toggle("Show Uttr in the Dock", isOn: Binding(
                    get: { store.settings.showInDock },
                    set: { show in
                        try? store.update { $0.showInDock = show }
                        DockIcon.apply(showInDock: store.settings.showInDock)
                        // Leaving the Dock also sends this window to the back,
                        // some of the time only after a moment.
                        WindowFocus.focusSettingsWindow()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            // Not if it was closed in the meantime.
                            _ = WindowFocus.focusOpenWindow()
                        }
                    }
                ))
                Text("Uttr stays in the menu bar either way.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                ShortcutControls(
                    store: store, appState: appState,
                    onBeginCapture: onBeginCapture, onCancelCapture: onCancelCapture,
                    fnUsage: fnUsage)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var indicatorSection: some View {
        Section("Recording Indicator") {
            Button("Preview") { onPreviewIndicator?() }
                .disabled(appState.dictationState != .idle)
            Text("Plays the transcribing animation: cloud colours, then on-device colours.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func lastCheckText(_ date: Date?) -> String {
        guard let date else { return "Last checked: Never" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Last checked: \(formatter.localizedString(for: date, relativeTo: Date()))"
    }
}
