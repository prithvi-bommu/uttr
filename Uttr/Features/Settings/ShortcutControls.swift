import SwiftUI

/// Choosing the dictation shortcut and how it records. Used by General
/// settings and by first-run setup, so both save the same settings.
struct ShortcutControls: View {
    @Bindable var store: ConfigurationStore
    let appState: AppState
    let onBeginCapture: () -> Void
    let onCancelCapture: () -> Void
    var fnUsage: FnUsageChecking = RealFnUsageService()

    @State private var fnGlobeAction: FnGlobeAction = .unknown

    var body: some View {
        shortcutRow
            .onAppear { refreshFnAction() }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: NSApplication.didBecomeActiveNotification
                )
            ) { _ in
                // Re-check after the user returns from System Settings.
                refreshFnAction()
            }

        triggerPicker

        Text(
            store.settings.dictationTrigger == .toggle
                ? "Press your shortcut once to start and again to stop. Press Escape to cancel. "
                    + "Recording stops by itself after 10 minutes."
                : "Recording stops by itself after 10 minutes. Press Escape to cancel."
        )
        .font(.caption)
        .foregroundStyle(.secondary)

        if showFnConflictWarning {
            fnConflictWarning
        }

        Text(
            "You can also use the 🌐/Fn key alone: first set System Settings → Keyboard → “Press 🌐 key to” "
                + "to “Do Nothing”, then click Change Shortcut and press and release the 🌐/Fn key. "
                + "Fn cannot be combined with other keys."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var shortcutRow: some View {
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
                Text(store.settings.hotkeyDisplay)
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
    }

    private var triggerPicker: some View {
        Picker("Recording:", selection: Binding(
            get: { store.settings.dictationTrigger },
            set: { newValue in try? store.update { $0.dictationTrigger = newValue } }
        )) {
            Text("Hold to talk — release to transcribe").tag(DictationTrigger.holdToTalk)
            Text("Tap to start, tap again to stop").tag(DictationTrigger.toggle)
        }
        .pickerStyle(.radioGroup)
        .disabled(appState.dictationState.isRecording)
    }

    private var fnConflictWarning: some View {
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
}

extension UttrSettings {
    /// The dictation shortcut as the user reads it.
    var hotkeyDisplay: String {
        Hotkey(keyCode: hotkey.keyCode, modifiers: Set(hotkey.modifiers)).displayString
    }
}
