import AppKit
import SwiftUI

/// One key per provider, entered once and used by every feature
/// (cloud transcription, AI Cleanup, AI Content).
struct APIKeysSettingsView: View {
    @Bindable var store: ConfigurationStore

    var body: some View {
        Form {
            Section {
                Text(
                    "Enter each provider\u{2019}s key once. Cloud transcription, AI Cleanup and "
                    + "AI Content all use these, so you choose only the provider and model there."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            ForEach(APIKeyProvider.allCases, id: \.self) { provider in
                APIKeyRow(provider: provider, key: keyBinding(provider))
            }

            Section {
                Text(
                    "Keys are saved in Uttr\u{2019}s local configuration file as plaintext and sent "
                    + "only to their own provider. Use a provider spending limit and do not use a "
                    + "high-privilege key."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("plaintextDisclosure")
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func keyBinding(_ provider: APIKeyProvider) -> Binding<String> {
        Binding(
            get: { store.settings.apiKeys[provider] },
            set: { newValue in
                try? store.update {
                    $0.apiKeys[provider] = newValue
                    $0.syncAPIKeys()
                }
            })
    }
}

/// Key field, Show, Test and a link to create a key, for one provider.
private struct APIKeyRow: View {
    let provider: APIKeyProvider
    @Binding var key: String
    var catalog = ModelCatalog()

    @State private var reveal = false
    @State private var testing = false
    @State private var result: String?

    private var hasKey: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section {
            LabeledContent("API Key") {
                HStack {
                    Group {
                        if reveal {
                            TextField("API Key", text: $key, prompt: Text("Paste your key"))
                        } else {
                            SecureField("API Key", text: $key, prompt: Text("Paste your key"))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    Toggle("Show", isOn: $reveal)
                        .toggleStyle(.checkbox)
                }
            }

            HStack {
                Button(testing ? "Testing…" : "Test Key") { runTest() }
                    .disabled(testing || !hasKey)
                if testing {
                    ProgressView().controlSize(.small)
                }
                if let result {
                    Text(result)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = provider.keysPageURL {
                    Button("Get a key…") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.link)
                }
            }
        } header: {
            Text(provider.displayName)
        } footer: {
            Text("Used by: \(provider.usedBy)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: key) { result = nil }
    }

    /// Lists the provider's models with the key: proves the key works
    /// without naming a model, and sends nothing but the key.
    private func runTest() {
        testing = true
        result = nil
        let current = key
        Task {
            do {
                _ = try await catalog.fetch(provider.catalogSource, apiKey: current)
                result = "✓ Key works."
            } catch {
                result = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            testing = false
        }
    }
}
