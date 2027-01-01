import SwiftUI

/// Step two of dictation: tidying the transcript before it is pasted.
/// On-device rules first (instant, offline), then optional AI Cleanup.
struct CleanupSettingsView: View {
    @Bindable var store: ConfigurationStore
    var paymentGateway: (any PaymentGateway)?
    var onOpenAPIKeys: (() -> Void)?
    @State private var showPaywall = false

    private var hasPremiumAccess: Bool {
        paymentGateway?.subscriptionStatus.hasPremiumAccess == true
    }

    private var ai: CloudPolishConfig { store.settings.cloudPolish }

    var body: some View {
        Form {
            onDeviceSection
            aiSection

            if hasPremiumAccess, ai.enabled, let provider = activeProvider {
                ModelPickerSection(
                    title: "\(provider.keyProvider.displayName) model",
                    model: aiBinding(provider.configPath.appending(path: \.model)),
                    source: provider.source,
                    keyProvider: provider.keyProvider,
                    apiKey: store.settings.apiKeys[provider.keyProvider],
                    onOpenAPIKeys: onOpenAPIKeys)

                AdvancedSection {
                    NumberStepperRow(
                        title: "Wait for AI Cleanup",
                        value: aiBinding(\.polishBudgetMs), range: CloudPolishConfig.budgetRange,
                        step: 250, unit: "ms",
                        help: "If it takes longer, Uttr pastes the on-device result instead.")
                    NumberStepperRow(
                        title: "Request timeout",
                        value: aiBinding(\.timeoutSeconds), range: 1...20, unit: "s",
                        help: "Longest a single AI Cleanup request may run.")
                }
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

    // MARK: - On device

    private var onDeviceSection: some View {
        Section {
            Toggle("Clean up on device", isOn: localBinding(\.enabled))
            if store.settings.localPolish.enabled {
                Toggle("Remove filler words (um, uh, …)", isOn: localBinding(\.removeFillers))
                Toggle("Collapse repeated words", isOn: localBinding(\.collapseDuplicates))
                Toggle("Capitalize sentences", isOn: localBinding(\.capitalizeSentences))
            }
        } header: {
            Text("On device")
        } footer: {
            Text("Instant and offline. Runs on every dictation before pasting.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - AI

    @ViewBuilder
    private var aiSection: some View {
        Section {
            if !hasPremiumAccess {
                ProFeatureBanner(
                    message: "AI Cleanup sends the transcript text to OpenAI, Anthropic or Gemini to "
                        + "fix punctuation and wording. Uttr Pro lets you use it with your own API key.",
                    onUpgrade: paymentGateway == nil ? nil : { showPaywall = true })
            } else {
                Toggle("Clean up with AI", isOn: aiBinding(\.enabled))
                if ai.enabled {
                    Picker("Provider", selection: aiProviderBinding) {
                        Text("OpenAI").tag(PolishProvider.openAI)
                        Text("Anthropic").tag(PolishProvider.anthropic)
                        Text("Gemini").tag(PolishProvider.gemini)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Skip for cloud transcripts (faster)", isOn: aiBinding(\.skipForCloudTranscripts))
                }
            }
        } header: {
            Text("AI Cleanup")
        } footer: {
            if hasPremiumAccess {
                Text(
                    ai.enabled && ai.skipForCloudTranscripts
                        ? "Runs only on on-device transcripts: cloud transcription is already punctuated. "
                            + "Only text is sent, never audio."
                        : "Runs after transcription. Only the transcript text is sent, never audio."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// Turning AI Cleanup on with no provider picked defaults to OpenAI,
    /// so there is no separate "None" state to explain.
    private var aiProviderBinding: Binding<PolishProvider> {
        Binding(
            get: { ai.provider == .none ? .openAI : ai.provider },
            set: { newValue in try? store.update { $0.cloudPolish.provider = newValue } })
    }

    private struct ProviderInfo {
        let keyProvider: APIKeyProvider
        let configPath: WritableKeyPath<CloudPolishConfig, ProviderConfig>
        let source: ModelCatalogSource
    }

    private var activeProvider: ProviderInfo? {
        switch aiProviderBinding.wrappedValue {
        case .none: nil
        case .openAI: ProviderInfo(keyProvider: .openAI, configPath: \.openAI, source: .openAIChat)
        case .anthropic: ProviderInfo(keyProvider: .anthropic, configPath: \.anthropic, source: .anthropic)
        case .gemini: ProviderInfo(keyProvider: .gemini, configPath: \.gemini, source: .geminiText)
        }
    }

    // MARK: - Bindings

    private func aiBinding<Value>(_ keyPath: WritableKeyPath<CloudPolishConfig, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings.cloudPolish[keyPath: keyPath] },
            set: { newValue in
                try? store.update {
                    $0.cloudPolish[keyPath: keyPath] = newValue
                    // Enabling with no provider chosen means the shown default.
                    if $0.cloudPolish.enabled, $0.cloudPolish.provider == .none {
                        $0.cloudPolish.provider = .openAI
                    }
                }
            })
    }

    private func localBinding<Value>(_ keyPath: WritableKeyPath<LocalPolishConfig, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings.localPolish[keyPath: keyPath] },
            set: { newValue in try? store.update { $0.localPolish[keyPath: keyPath] = newValue } })
    }
}
