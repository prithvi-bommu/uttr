import SwiftUI

/// Setup screen for choosing the shortcut and hold or tap-to-toggle.
struct ShortcutStepView: View {
    let store: ConfigurationStore
    let appState: AppState
    /// Recording a new shortcut needs Input Monitoring.
    let canCapture: Bool
    let needsRelaunch: Bool
    let onBeginCapture: () -> Void
    let onCancelCapture: () -> Void
    let onFix: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "command")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("Choose Your Shortcut")
                .font(.title2)
                .fontWeight(.bold)

            Text("Keep the one shown or pick your own.")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                ShortcutControls(
                    store: store, appState: appState,
                    onBeginCapture: onBeginCapture, onCancelCapture: onCancelCapture)
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(!canCapture)

            if needsRelaunch {
                RelaunchNotice(setupReturns: true)
            }

            if !canCapture {
                HStack {
                    Text("Allow Input Monitoring first to change the shortcut.")
                        .font(.callout)
                        .foregroundStyle(.orange)
                    Button("Fix", action: onFix)
                }
            }
        }
        .onDisappear {
            if appState.dictationState == .awaitingHotkey {
                onCancelCapture()
            }
        }
    }
}
