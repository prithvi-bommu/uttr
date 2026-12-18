import SwiftUI

/// Model + API key + "Test Key…" for one cloud provider. Shared by cloud
/// transcription and AI cleanup so both behave identically.
///
/// The model is a dropdown: known-good suggestions, plus the provider's live
/// model list (fetched with the key once one is entered), plus "Custom…" for
/// any other model ID.
struct ProviderCredentialsSection: View {
    let title: String
    @Binding var apiKey: String
    @Binding var model: String
    let source: ModelCatalogSource
    let disclosure: String
    /// Runs the provider's key/model check (sends only the key and model name).
    let testKey: (_ apiKey: String, _ model: String) async -> PolishTestResult
    var catalog = ModelCatalog()

    @State private var revealKey = false
    @State private var testing = false
    @State private var testResult: String?
    @State private var customModel = false
    @State private var fetchedModels: [String] = []
    @State private var fetchStatus: String?
    @State private var fetching = false

    private static let customTag = "__uttr_custom_model__"

    private var suggestions: [String] { ModelCatalog.suggestions(for: source) }
    private var defaultModel: String { suggestions.first ?? "" }
    private var hasKey: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Section(title) {
            Picker("Model", selection: modelSelection) {
                ForEach(ModelCatalog.options(suggestions: suggestions, fetched: fetchedModels, current: model),
                        id: \.self) { id in
                    Text(id == defaultModel ? "\(id) (default)" : id).tag(id)
                }
                Divider()
                Text("Custom…").tag(Self.customTag)
            }

            if customModel {
                TextField("Custom model", text: $model, prompt: Text("Exact model ID from the provider"))
            }

            HStack {
                Button(fetching ? "Loading models…" : "Refresh Model List") { Task { await loadModels() } }
                    .disabled(fetching || !hasKey)
                if let fetchStatus {
                    Text(fetchStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !hasKey {
                    Text("Add your API key to see all of this provider\u{2019}s models.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("API Key") {
                HStack {
                    Group {
                        if revealKey {
                            TextField("API Key", text: $apiKey, prompt: Text("Paste your key"))
                        } else {
                            SecureField("API Key", text: $apiKey, prompt: Text("Paste your key"))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    Toggle("Show", isOn: $revealKey)
                        .toggleStyle(.checkbox)
                }
            }

            HStack {
                Button(testing ? "Testing…" : "Test Key…") { runTest() }
                    .disabled(testing || !hasKey)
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
        // A different provider is a different key and model list.
        .onChange(of: title) {
            testResult = nil
            fetchedModels = []
            fetchStatus = nil
            customModel = false
        }
        // Load the live list when the section appears, the provider changes,
        // or the key changes (debounced while typing).
        .task(id: "\(title)|\(apiKey)") {
            guard hasKey else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            await loadModels()
        }
    }

    private var modelSelection: Binding<String> {
        Binding(
            get: { customModel ? Self.customTag : model },
            set: { newValue in
                if newValue == Self.customTag {
                    customModel = true
                } else {
                    customModel = false
                    model = newValue
                }
            })
    }

    private func loadModels() async {
        fetching = true
        defer { fetching = false }
        do {
            let models = try await catalog.fetch(source, apiKey: apiKey)
            fetchedModels = models
            fetchStatus = models.isEmpty
                ? "No matching models found; the suggestions are shown."
                : "\(models.count) models available."
        } catch {
            fetchStatus = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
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

/// A numeric setting shown as "Label   value unit  [−|+]" so it is clearly
/// adjustable (a bare text field rendered as plain text in grouped forms).
struct NumberStepperRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let unit: String
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Stepper(value: clampedValue, in: range, step: step) {
                LabeledContent(title) {
                    Text("\(value) \(unit)")
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            if let help {
                Text(help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var clampedValue: Binding<Int> {
        Binding(
            get: { min(max(value, range.lowerBound), range.upperBound) },
            set: { value = min(max($0, range.lowerBound), range.upperBound) })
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
