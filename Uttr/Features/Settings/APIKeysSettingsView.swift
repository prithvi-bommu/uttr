import AppKit
import SwiftUI

/// One key per provider, entered once and used by every feature
/// (cloud transcription, AI Content).
struct APIKeysSettingsView: View {
    @Bindable var store: ConfigurationStore
    var paymentGateway: (any PaymentGateway)?
    var onOpenTranscription: (() -> Void)?
    @State private var showPaywall = false

    private var hasPlan: Bool {
        paymentGateway?.subscriptionStatus.hasPremiumAccess == true
    }

    var body: some View {
        Form {
            notice

            Section {
                Text(
                    "Enter each provider\u{2019}s key once. Cloud transcription and "
                    + "AI Content both use these, so you choose only the provider and model there."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            ForEach(APIKeyProvider.allCases, id: \.self) { provider in
                APIKeyRow(provider: provider, key: keyBinding(provider), hasPlan: hasPlan)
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
        .sheet(isPresented: $showPaywall) {
            if let paymentGateway {
                UttrPaywallView(paymentGateway: paymentGateway, onDismiss: { showPaywall = false })
            }
        }
    }

    @ViewBuilder
    private var notice: some View {
        switch APIKeyNotice(hasPlan: hasPlan, settings: store.settings) {
        case .needsPlan:
            Section {
                ProFeatureBanner(
                    message: "A key alone doesn\u{2019}t turn on cloud dictation. With Uttr Pro, Uttr uses your "
                        + "key for cloud transcription and AI Content. You can add and test one now; it "
                        + "isn\u{2019}t used until then."
                        + (paymentGateway?.minutes.isShown == true ? " Uttr minutes don\u{2019}t need a key." : ""),
                    onUpgrade: paymentGateway == nil ? nil : { showPaywall = true })
            }
        case .notUsedForDictation:
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Dictation isn\u{2019}t using your key", systemImage: "info.circle")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(
                        "To dictate with it, open Transcription and choose Cloud, your own API key, and the "
                        + "provider your key is from."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let onOpenTranscription {
                        Button("Open Transcription", action: onOpenTranscription)
                            .controlSize(.small)
                            .padding(.top, 2)
                    }
                }
                .padding(.vertical, 4)
            }
        case nil:
            EmptyView()
        }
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
    let hasPlan: Bool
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
                result = APIKeyNotice.keyWorks(hasPlan: hasPlan)
            } catch {
                result = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            testing = false
        }
    }
}
