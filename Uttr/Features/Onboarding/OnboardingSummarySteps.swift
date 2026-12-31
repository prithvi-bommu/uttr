import SwiftUI

/// The opening and closing screens.
extension OnboardingView {
    var welcomeStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.blue)

            Text("Welcome to Uttr")
                .font(.title)
                .fontWeight(.bold)

            Text("Speak instead of typing: press your shortcut, talk, and Uttr pastes the words "
                 + "into the app you are using.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Text(AudioPrivacy(settings: store.settings).sentence)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    var reauthorizeStep: some View {
        let text = ReauthorizeText(setupIncomplete: store.settings.setupIncomplete)
        return VStack(spacing: 16) {
            Image(systemName: "lock.rotation")
                .font(.system(size: 56))
                .foregroundStyle(.orange)

            Text(text.title)
                .font(.title2)
                .fontWeight(.bold)
                .multilineTextAlignment(.center)

            Text(text.detail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(permissions.missing, id: \.self) { permission in
                    Label(PasteAccessGuidance.title(for: permission), systemImage: "circle")
                }
            }
        }
    }

    var doneStep: some View {
        let missing = permissions.missing
        let ready = missing.isEmpty && !needsRelaunch
        return VStack(spacing: 16) {
            Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(ready ? .green : .orange)

            Text(ready ? "You're All Set" : "Almost there")
                .font(.title)
                .fontWeight(.bold)

            if missing.isEmpty {
                Text("Your dictation shortcut is:")
                    .foregroundStyle(.secondary)

                Text(store.settings.hotkeyDisplay)
                    .font(.title3)
                    .fontWeight(.medium)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text("Uttr can't dictate until these are allowed:")
                    .foregroundStyle(.secondary)
                MissingPermissionList(missing: missing, onFix: { fix($0) })
            }

            if needsRelaunch {
                RelaunchNotice(setupReturns: flow?.mode == .firstRun)
            }

            HStack(spacing: 8) {
                Image(systemName: DictationState.idle.menuBarIcon)
                    .font(.title2)
                Text("Uttr lives in the menu bar, at the top of your screen. Look for this icon.")
            }
            .padding(.top, 8)

            Text("Change the shortcut and other options in Settings from that menu.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Missing permissions, each with a button back to the screen that grants it.
struct MissingPermissionList: View {
    let missing: [SetupPermission]
    let onFix: (SetupPermission) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(missing, id: \.self) { permission in
                HStack {
                    Label(PasteAccessGuidance.title(for: permission), systemImage: "xmark.circle.fill")
                        .foregroundStyle(.red)
                    Spacer()
                    Button("Fix") { onFix(permission) }
                }
            }
        }
        .padding()
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
