import SwiftUI

struct TranscriptionSettingsView: View {
    @Bindable var store: ConfigurationStore
    var coordinator: TranscriptionCoordinator?
    var paymentGateway: (any PaymentGateway)?
    var onSelectionChanged: (() -> Void)?
    var keyTester = PolishKeyTester()
    @State private var showPaywall = false

    private var hasPremiumAccess: Bool {
        paymentGateway?.subscriptionStatus.hasPremiumAccess == true
    }

    private var engine: TranscriptionEngineSelection { store.settings.transcriptionEngine }

    var body: some View {
        Form {
            Section("Transcription Engine") {
                Picker("Engine:", selection: Binding(
                    get: { store.settings.transcriptionEngine },
                    set: { newValue in
                        try? store.update { $0.transcriptionEngine = newValue }
                        onSelectionChanged?()
                    }
                )) {
                    Text("Automatic").tag(TranscriptionEngineSelection.automatic)
                    Text("System Speech (Experimental; macOS 26+)").tag(TranscriptionEngineSelection.systemSpeech)
                    Text("WhisperKit (on device)").tag(TranscriptionEngineSelection.whisperKit)
                    Text("Cloud — OpenAI, Gemini or Meta Muse (Uttr Pro)").tag(TranscriptionEngineSelection.cloud)
                }
                .pickerStyle(.radioGroup)

                engineCaption
            }

            if engine == .cloud {
                cloudSections
            }

            if engine != .systemSpeech {
                whisperKitSection
            }

            CloudPolishSection(
                store: store,
                hasPremiumAccess: hasPremiumAccess,
                onUpgrade: upgradeAction,
                keyTester: keyTester)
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
    private var engineCaption: some View {
        switch engine {
        case .automatic:
            caption("Uttr uses WhisperKit. System Speech is available as an opt-in on macOS 26+.")
        case .systemSpeech:
            caption("System Speech is unavailable on this macOS version. "
                    + "WhisperKit will be used until macOS 26+ support lands.")
        case .whisperKit:
            caption("Audio is transcribed on your Mac and never leaves it.")
        case .cloud:
            caption("Your recorded audio is sent to the selected provider for transcription. "
                    + "If the request fails, Uttr transcribes on device with WhisperKit instead.")
        }
    }

    @ViewBuilder
    private var cloudSections: some View {
        if !hasPremiumAccess {
            Section("Cloud Transcription") {
                ProFeatureBanner(
                    message: "Cloud transcription uses OpenAI, Gemini or Meta Muse speech models for higher "
                        + "accuracy. Until you upgrade, Uttr keeps transcribing on device with WhisperKit.",
                    onUpgrade: upgradeAction)
            }
        } else {
            Section("Cloud Transcription") {
                Picker("Provider:", selection: cloudBinding(\.provider)) {
                    ForEach(CloudTranscriptionProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Request timeout:")
                    TextField("", value: Binding(
                        get: { store.settings.cloudTranscription.timeoutSeconds },
                        set: { newValue in
                            let range = CloudTranscriptionConfig.timeoutRange
                            let clamped = max(range.lowerBound, min(range.upperBound, newValue))
                            try? store.update { $0.cloudTranscription.timeoutSeconds = clamped }
                        }
                    ), format: .number)
                    .frame(width: 60)
                    Text("seconds (5–60)").foregroundStyle(.secondary)
                }
                if CloudTranscriberFactory.make(config: store.settings.cloudTranscription) == nil {
                    Text("Add an API key below. Until then Uttr uses WhisperKit.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            let provider = store.settings.cloudTranscription.provider
            let keyPath = CloudTranscriptionConfig.keyPath(for: provider)
            ProviderCredentialsSection(
                title: "Cloud Transcription — \(provider.displayName)",
                apiKey: cloudBinding(keyPath.appending(path: \.apiKey)),
                model: cloudBinding(keyPath.appending(path: \.model)),
                defaultModel: CloudTranscriptionConfig.defaultModel(for: provider),
                disclosure: "Your recorded audio and this API key are sent only to \(provider.displayName). "
                    + "The key is saved in Uttr\u{2019}s local configuration file as plaintext; "
                    + "use a provider spending limit.",
                testKey: { [keyTester] key, model in
                    await keyTester.test(
                        transcriptionProvider: provider,
                        config: ProviderConfig(apiKey: key, model: model),
                        timeoutSeconds: 10)
                })
        }
    }

    private var whisperKitSection: some View {
        Section(engine == .cloud ? "WhisperKit Model (offline fallback)" : "WhisperKit Model") {
            Picker("Model:", selection: Binding(
                get: { store.settings.whisperModel },
                set: { newValue in
                    try? store.update { $0.whisperModel = newValue }
                    onSelectionChanged?()
                }
            )) {
                Text("Tiny (fastest, lowest accuracy)").tag("tiny.en")
                Text("Base (fast)").tag("base.en")
                Text("Small (default balance)").tag("small.en")
                Text("Medium (slower, more accurate)").tag("medium.en")
            }

            HStack {
                Button("Download Selected Model") {
                    onSelectionChanged?()
                }
                .disabled(coordinator?.preparationState == .preparing)
                Spacer()
                Text(coordinator?.preparationState.statusText ?? ModelPreparationState.notPrepared.statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }
        }
    }

    private var upgradeAction: (() -> Void)? {
        paymentGateway == nil ? nil : { showPaywall = true }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func cloudBinding<Value>(
        _ keyPath: WritableKeyPath<CloudTranscriptionConfig, Value>
    ) -> Binding<Value> {
        Binding(
            get: { store.settings.cloudTranscription[keyPath: keyPath] },
            set: { newValue in try? store.update { $0.cloudTranscription[keyPath: keyPath] = newValue } })
    }

    private var statusColor: Color {
        switch coordinator?.preparationState {
        case .ready: .green
        case .failed: .red
        default: .secondary
        }
    }
}
