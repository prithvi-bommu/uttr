import SwiftUI

/// How speech becomes text: the engine (on device or cloud), the cloud
/// provider and model, the offline WhisperKit model, and tidying the text on
/// device before it is pasted. Keys live in API Keys.
struct TranscriptionSettingsView: View {
    @Bindable var store: ConfigurationStore
    var coordinator: TranscriptionCoordinator?
    var paymentGateway: (any PaymentGateway)?
    var onSelectionChanged: (() -> Void)?
    var onOpenAPIKeys: (() -> Void)?
    @State private var showPaywall = false

    private var hasPremiumAccess: Bool {
        paymentGateway?.subscriptionStatus.hasPremiumAccess == true
    }

    private var engine: TranscriptionEngineSelection { store.settings.transcriptionEngine }

    /// False leaves this tab exactly as it is without minutes.
    private var showsMinutes: Bool { paymentGateway?.minutes.isShown == true }

    private var usesMinutes: Bool { store.settings.cloudTranscription.source == .minutes }

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Transcribe with", selection: Binding(
                    get: { store.settings.transcriptionEngine },
                    set: { newValue in
                        try? store.update { $0.transcriptionEngine = newValue }
                        onSelectionChanged?()
                    }
                )) {
                    Text("On device (WhisperKit)").tag(TranscriptionEngineSelection.whisperKit)
                    Text(showsMinutes ? "Cloud (your own API key or minutes)" : "Cloud (your own API key)")
                        .tag(TranscriptionEngineSelection.cloud)
                    Text("Automatic").tag(TranscriptionEngineSelection.automatic)
                    Text("System Speech (experimental, macOS 26+)").tag(TranscriptionEngineSelection.systemSpeech)
                }
                .pickerStyle(.radioGroup)

                caption(engineCaption)
            }

            if engine == .cloud {
                if showsMinutes {
                    sourceSection
                }
                if usesMinutes {
                    minutesSection
                } else {
                    cloudSections
                }
            }

            if engine != .systemSpeech {
                whisperKitSection
            }

            textCleanupSection

            if engine == .cloud, !usesMinutes, hasPremiumAccess {
                AdvancedSection {
                    NumberStepperRow(
                        title: "Cloud request timeout",
                        value: cloudBinding(\.timeoutSeconds),
                        range: CloudTranscriptionConfig.timeoutRange, unit: "s",
                        help: "If the provider takes longer, Uttr transcribes on device instead.")
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .task(id: paymentGateway?.account.state.account?.id) {
            await paymentGateway?.minutes.refresh()
        }
        .sheet(isPresented: $showPaywall) {
            if let paymentGateway {
                UttrPaywallView(paymentGateway: paymentGateway, onDismiss: { showPaywall = false })
            }
        }
    }

    private var engineCaption: String {
        switch engine {
        case .whisperKit:
            "Private and offline: audio never leaves your Mac."
        case .cloud where usesMinutes:
            "Your recording goes through Uttr\u{2019}s server to OpenAI. If minutes can\u{2019}t be used, "
                + "Uttr transcribes on device instead."
        case .cloud:
            "Most accurate. Your recording is sent to the provider below; if that fails, "
                + "Uttr transcribes on device instead."
        case .automatic:
            "Uses on-device WhisperKit."
        case .systemSpeech:
            "Apple\u{2019}s on-device speech engine. Not available on this macOS version yet, "
                + "so WhisperKit is used."
        }
    }

    private var sourceSection: some View {
        Section {
            Picker("Dictate with", selection: Binding(
                get: { store.settings.cloudTranscription.source },
                set: { newValue in
                    try? store.update { $0.cloudTranscription.source = newValue }
                    onSelectionChanged?()
                }
            )) {
                Text("Uttr minutes").tag(CloudTranscriptionSource.minutes)
                Text("My own API key").tag(CloudTranscriptionSource.ownKey)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private var minutesSection: some View {
        if let paymentGateway {
            Section {
                MinutesBalanceView(minutes: paymentGateway.minutes)
                if paymentGateway.minutes.isOffered {
                    Button("Get Minutes\u{2026}") { showPaywall = true }
                }
            } footer: {
                caption("AI Content does not use minutes.")
            }
        }
    }

    @ViewBuilder
    private var cloudSections: some View {
        if !hasPremiumAccess {
            Section("Cloud") {
                ProFeatureBanner(
                    message: "Uttr Pro lets you use your own OpenAI, Gemini or Meta key for higher accuracy. "
                        + "Until then, Uttr keeps transcribing on device.",
                    onUpgrade: upgradeAction)
            }
        } else {
            let provider = store.settings.cloudTranscription.provider
            let keyProvider = Self.keyProvider(for: provider)
            Section("Cloud") {
                Picker("Provider", selection: cloudBinding(\.provider)) {
                    ForEach(CloudTranscriptionProvider.allCases, id: \.self) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
            }
            if provider == .openAI {
                Section {
                    Toggle("Transcribe while you speak", isOn: cloudBinding(\.streaming))
                } footer: {
                    Text(
                        store.settings.cloudTranscription.streaming
                            ? "Faster: audio streams to OpenAI live while you hold the key, so text is ready "
                                + "sooner. Uses \(RealtimeTranscriptionProtocol.model) (about $0.017/min vs "
                                + "$0.0045/min for uploading). If streaming is blocked, Uttr uploads the "
                                + "recording instead. Turn off where live streaming isn\u{2019}t allowed."
                            : "Off: the recording is uploaded after you release the key, using the model below."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            ModelPickerSection(
                title: "\(provider.displayName) model",
                model: cloudBinding(CloudTranscriptionConfig.keyPath(for: provider).appending(path: \.model)),
                source: .forTranscription(provider),
                keyProvider: keyProvider,
                apiKey: store.settings.apiKeys[keyProvider],
                onOpenAPIKeys: onOpenAPIKeys)
        }
    }

    private var whisperKitSection: some View {
        Section(engine == .cloud ? "On-device model (used if the cloud fails)" : "On-device model") {
            Picker("Model", selection: Binding(
                get: { store.settings.whisperModel },
                set: { newValue in
                    try? store.update { $0.whisperModel = newValue }
                    onSelectionChanged?()
                }
            )) {
                Text("Tiny (fastest, least accurate)").tag("tiny.en")
                Text("Base (fast)").tag("base.en")
                Text("Small (balanced, default)").tag("small.en")
                Text("Medium (slower, more accurate)").tag("medium.en")
            }

            HStack {
                Text(coordinator?.preparationState.statusText ?? ModelPreparationState.notPrepared.statusText)
                    .font(.caption)
                    .foregroundStyle(statusColor)
                Spacer()
                if case .failed = coordinator?.preparationState {
                    Button("Retry Download") { onSelectionChanged?() }
                        .controlSize(.small)
                }
            }
        }
    }

    private var textCleanupSection: some View {
        Section {
            Toggle("Clean up on device", isOn: localBinding(\.enabled))
            if store.settings.localPolish.enabled {
                Toggle("Remove filler words (um, uh, …)", isOn: localBinding(\.removeFillers))
                Toggle("Collapse repeated words", isOn: localBinding(\.collapseDuplicates))
                Toggle("Capitalize sentences", isOn: localBinding(\.capitalizeSentences))
            }
        } header: {
            Text("Text cleanup")
        } footer: {
            caption("Instant and offline. Runs on every dictation before pasting.")
        }
    }

    static func keyProvider(for provider: CloudTranscriptionProvider) -> APIKeyProvider {
        switch provider {
        case .openAI: .openAI
        case .gemini: .gemini
        case .meta: .meta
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

    private func localBinding(_ keyPath: WritableKeyPath<LocalPolishConfig, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings.localPolish[keyPath: keyPath] },
            set: { newValue in try? store.update { $0.localPolish[keyPath: keyPath] = newValue } })
    }

    private var statusColor: Color {
        switch coordinator?.preparationState {
        case .ready: .green
        case .failed: .red
        default: .secondary
        }
    }
}
