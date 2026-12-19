import SwiftUI

/// "AI Cleanup" (cloud text polish, Uttr Pro): after transcription, the
/// transcript text is sent to OpenAI, Anthropic or Gemini for cleanup.
/// Lives in the Transcription tab next to the engine choice.
struct CloudPolishSection: View {
    @Bindable var store: ConfigurationStore
    let hasPremiumAccess: Bool
    let onUpgrade: (() -> Void)?
    var keyTester = PolishKeyTester()

    var body: some View {
        Section("AI Cleanup") {
            if !hasPremiumAccess {
                ProFeatureBanner(
                    message: "AI Cleanup sends your transcript to OpenAI, Anthropic or Gemini "
                        + "for natural punctuation and wording. Upgrade to Uttr Pro to enable it.",
                    onUpgrade: onUpgrade)
            } else {
                Toggle("Clean up transcripts with AI", isOn: binding(\.enabled))
                Picker("Provider:", selection: binding(\.provider)) {
                    Text("None").tag(PolishProvider.none)
                    Text("OpenAI").tag(PolishProvider.openAI)
                    Text("Anthropic").tag(PolishProvider.anthropic)
                    Text("Gemini").tag(PolishProvider.gemini)
                }
                .pickerStyle(.segmented)
                .disabled(!store.settings.cloudPolish.enabled)
                Text(
                    "Runs after transcription. Only the transcript text is sent to the "
                    + "selected provider; audio is never sent by AI Cleanup."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                if store.settings.cloudPolish.enabled, store.settings.cloudPolish.provider == .none {
                    Text("Choose a provider to turn AI Cleanup on.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Toggle("Skip for cloud transcripts (faster)", isOn: binding(\.skipForCloudTranscripts))
                    .disabled(!store.settings.cloudPolish.enabled)
                Text(
                    "Cloud transcription already returns punctuated text, so skipping AI Cleanup "
                    + "saves about a second per dictation. On-device transcripts, including cloud "
                    + "requests that fell back to WhisperKit, are still cleaned up."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }

        if hasPremiumAccess, store.settings.cloudPolish.enabled,
           let provider = activeProvider {
            ProviderCredentialsSection(
                title: "AI Cleanup — \(provider.title)",
                apiKey: binding(provider.keyPath.appending(path: \.apiKey)),
                model: binding(provider.keyPath.appending(path: \.model)),
                source: provider.source,
                disclosure: Self.keyDisclosure,
                testKey: { [keyTester, store] key, model in
                    await keyTester.test(
                        provider: store.settings.cloudPolish.provider,
                        config: ProviderConfig(apiKey: key, model: model),
                        timeoutSeconds: store.settings.cloudPolish.timeoutSeconds)
                })

            Section("AI Cleanup Timing") {
                NumberStepperRow(
                    title: "Wait for cleanup",
                    value: binding(\.polishBudgetMs), range: CloudPolishConfig.budgetRange, step: 250, unit: "ms",
                    help: "If cleanup takes longer, Uttr pastes the uncleaned text instead.")
                NumberStepperRow(
                    title: "Request timeout",
                    value: binding(\.timeoutSeconds), range: 1...20, unit: "s",
                    help: "Longest a single cleanup request may run.")
            }
        }
    }

    private struct ProviderInfo {
        let title: String
        let keyPath: WritableKeyPath<CloudPolishConfig, ProviderConfig>
        let source: ModelCatalogSource
    }

    private var activeProvider: ProviderInfo? {
        switch store.settings.cloudPolish.provider {
        case .none: nil
        case .openAI: ProviderInfo(title: "OpenAI", keyPath: \.openAI, source: .openAIChat)
        case .anthropic: ProviderInfo(title: "Anthropic", keyPath: \.anthropic, source: .anthropic)
        case .gemini: ProviderInfo(title: "Gemini", keyPath: \.gemini, source: .geminiText)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CloudPolishConfig, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings.cloudPolish[keyPath: keyPath] },
            set: { newValue in try? store.update { $0.cloudPolish[keyPath: keyPath] = newValue } })
    }

    static let keyDisclosure =
        "Your API key is saved in Uttr\u{2019}s local configuration file as plaintext. "
        + "It is sent only to the provider you select. Use a provider spending limit "
        + "and do not use a high-privilege key."
}
