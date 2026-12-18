import SwiftUI

/// Model + API key + "Test Key…" for one cloud provider. Shared by cloud
/// transcription and AI cleanup so both behave identically.
struct ProviderCredentialsSection: View {
    let title: String
    @Binding var apiKey: String
    @Binding var model: String
    let defaultModel: String
    let disclosure: String
    /// Runs the provider's key/model check (sends only the key and model name).
    let testKey: (_ apiKey: String, _ model: String) async -> PolishTestResult

    @State private var revealKey = false
    @State private var testing = false
    @State private var testResult: String?

    var body: some View {
        Section(title) {
            HStack {
                Text("Model:")
                TextField("Model", text: $model)
                    .textFieldStyle(.roundedBorder)
                Button("Reset") { model = defaultModel }
            }

            HStack {
                Text("API Key:")
                if revealKey {
                    TextField("API Key", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                } else {
                    SecureField("API Key", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                }
                Toggle("Show", isOn: $revealKey)
                    .toggleStyle(.checkbox)
            }

            HStack {
                Button(testing ? "Testing…" : "Test Key…") { runTest() }
                    .disabled(testing || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if testing {
                    ProgressView().controlSize(.small)
                }
            }

            if let testResult {
                Text(testResult)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(disclosure)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .accessibilityIdentifier("plaintextDisclosure")
        }
        // A different provider is a different key: drop the stale result.
        .onChange(of: title) { testResult = nil }
    }

    private func runTest() {
        testing = true
        testResult = nil
        let key = apiKey
        let modelName = model
        Task {
            let result = await testKey(key, modelName)
            testResult = result.displayText
            testing = false
        }
    }
}

/// Locked state shown to free users on a Uttr Pro feature.
struct ProFeatureBanner: View {
    let message: String
    /// nil when there is no gateway to buy through.
    let onUpgrade: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Uttr Pro Feature", systemImage: "lock.fill")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let onUpgrade {
                Button("Upgrade to Uttr Pro", action: onUpgrade)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
