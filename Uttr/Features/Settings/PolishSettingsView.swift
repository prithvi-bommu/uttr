import SwiftUI

/// On-device, rule-based cleanup. Cloud AI cleanup lives in the
/// Transcription tab (`CloudPolishSection`).
struct PolishSettingsView: View {
    @Bindable var store: ConfigurationStore

    var body: some View {
        Form {
            Section("Local Cleanup (offline)") {
                Toggle("Clean up transcript on device", isOn: Binding(
                    get: { store.settings.localPolish.enabled },
                    set: { newValue in
                        try? store.update { $0.localPolish.enabled = newValue }
                    }
                ))
                Text(
                    "Runs a fast rule-based pass entirely on your Mac — no network, "
                    + "no API key. Applied after transcription and before pasting."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.settings.localPolish.enabled {
                    Toggle("Remove filler words (um, uh, …)", isOn: Binding(
                        get: { store.settings.localPolish.removeFillers },
                        set: { newValue in
                            try? store.update { $0.localPolish.removeFillers = newValue }
                        }
                    ))
                    Toggle("Collapse repeated words", isOn: Binding(
                        get: { store.settings.localPolish.collapseDuplicates },
                        set: { newValue in
                            try? store.update { $0.localPolish.collapseDuplicates = newValue }
                        }
                    ))
                    Toggle("Capitalize sentences", isOn: Binding(
                        get: { store.settings.localPolish.capitalizeSentences },
                        set: { newValue in
                            try? store.update { $0.localPolish.capitalizeSentences = newValue }
                        }
                    ))
                }
            }

            Section("AI Cleanup") {
                Text(
                    "AI Cleanup with OpenAI, Anthropic or Gemini (Uttr Pro) is in the "
                    + "Transcription tab, next to the transcription engine."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
