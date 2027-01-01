import SwiftUI

/// AI Content mode: a second hotkey (⌥A) whose transcript is sent to an AI
/// as a request, and the AI's answer is pasted. OpenAI and Anthropic use the
/// shared keys from API Keys; a custom endpoint or local tool is set up here.
struct AIContentSettingsView: View {
    @Bindable var store: ConfigurationStore
    var paymentGateway: (any PaymentGateway)?
    /// Re-registers the AI hotkey when the enabled state changes.
    var onConfigChanged: (() -> Void)?
    var onOpenAPIKeys: (() -> Void)?
    @State private var revealKey = false
    @State private var showPaywall = false

    private var hasPremiumAccess: Bool {
        paymentGateway?.subscriptionStatus.hasPremiumAccess == true
    }

    private var config: AIContentConfig { store.settings.aiContent }

    var body: some View {
        Form {
            Section {
                if !hasPremiumAccess {
                    ProFeatureBanner(
                        message: "Hold ⌥A and speak a request (\u{201C}write an email to…\u{201D}). "
                            + "The AI\u{2019}s answer is pasted instead of your words. "
                            + "Uttr Pro lets you use it with your own API key.",
                        onUpgrade: paymentGateway == nil ? nil : { showPaywall = true })
                } else {
                    Toggle("Enable AI Content (⌥A)", isOn: Binding(
                        get: { config.enabled },
                        set: { newValue in
                            try? store.update { $0.aiContent.enabled = newValue }
                            onConfigChanged?()
                        }
                    ))
                }
            } header: {
                Text("AI Content")
            } footer: {
                if hasPremiumAccess {
                    Text(
                        "Hold ⌥A and speak a request (\u{201C}write an email to…\u{201D}). Your words are "
                        + "transcribed with your Transcription engine, the text is sent to the AI below, "
                        + "and its answer is pasted."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            if config.enabled, hasPremiumAccess {
                Section("AI") {
                    Picker("Use", selection: binding(\.provider)) {
                        Text("OpenAI").tag(AIProviderKind.openAI)
                        Text("Anthropic").tag(AIProviderKind.anthropic)
                        Text("Custom endpoint (OpenAI-compatible)").tag(AIProviderKind.httpEndpoint)
                        Text("Command-line tool").tag(AIProviderKind.commandLine)
                    }
                    .pickerStyle(.radioGroup)
                }

                switch config.provider {
                case .openAI:
                    ModelPickerSection(
                        title: "OpenAI model", model: binding(\.openAI.model), source: .openAIChat,
                        keyProvider: .openAI, apiKey: store.settings.apiKeys.openAI,
                        onOpenAPIKeys: onOpenAPIKeys)
                case .anthropic:
                    ModelPickerSection(
                        title: "Anthropic model", model: binding(\.anthropic.model), source: .anthropic,
                        keyProvider: .anthropic, apiKey: store.settings.apiKeys.anthropic,
                        onOpenAPIKeys: onOpenAPIKeys)
                case .httpEndpoint:
                    customEndpointSection
                case .commandLine:
                    cliSection
                }

                promptSection

                AdvancedSection {
                    NumberStepperRow(
                        title: "Request timeout",
                        value: binding(\.timeoutSeconds), range: 5...120, step: 5, unit: "s",
                        help: "Longest the AI may take to answer.")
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

    private var promptSection: some View {
        Section {
            TextEditor(text: binding(\.systemPrompt))
                .font(.caption.monospaced())
                .frame(height: 70)
            Button("Reset to Default") {
                try? store.update { $0.aiContent.systemPrompt = AIContentConfig.defaultSystemPrompt }
            }
            .controlSize(.small)
        } header: {
            Text("Instructions for the AI")
        } footer: {
            Text("Sent with every request so the answer pastes cleanly.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var customEndpointSection: some View {
        Section {
            TextField("Base URL", text: binding(\.http.baseURL), prompt: Text("http://localhost:11434/v1"))
            TextField("Model", text: binding(\.http.model), prompt: Text("Model name on that server"))
            LabeledContent("API Key") {
                HStack {
                    Group {
                        if revealKey {
                            TextField("API Key", text: binding(\.http.apiKey), prompt: Text("Optional"))
                        } else {
                            SecureField("API Key", text: binding(\.http.apiKey), prompt: Text("Optional"))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    Toggle("Show", isOn: $revealKey).toggleStyle(.checkbox)
                }
            }
        } header: {
            Text("Custom endpoint")
        } footer: {
            Text(
                "Any OpenAI-compatible chat server: a local model (Ollama, LM Studio) or a gateway. "
                + "Most local servers need no key. This key is separate from API Keys."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var cliSection: some View {
        Section {
            TextField("Executable", text: binding(\.cli.executablePath), prompt: Text("/path/to/tool"))
                .font(.body.monospaced())
            TextField("Arguments", text: Binding(
                get: { config.cli.arguments.joined(separator: " ") },
                set: { value in
                    try? store.update { $0.aiContent.cli.arguments = value.split(separator: " ").map(String.init) }
                }
            ), prompt: Text("space-separated; {prompt} is replaced by your request"))
            .font(.body.monospaced())
        } header: {
            Text("Command-line tool")
        } footer: {
            Text(
                "Runs a local tool: your request goes to its input (or replaces {prompt}) and "
                + "its output is pasted. Nothing leaves this Mac unless the tool sends it."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AIContentConfig, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings.aiContent[keyPath: keyPath] },
            set: { newValue in try? store.update { $0.aiContent[keyPath: keyPath] = newValue } })
    }
}
