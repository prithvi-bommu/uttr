import SwiftUI

/// Model choice for one cloud provider. The API key itself lives in
/// Settings → API Keys; this section only reads it to load the provider's
/// live model list, and points there when it is missing.
///
/// The model is a dropdown: known-good suggestions, plus the provider's live
/// model list, plus "Custom…" for any other model ID.
struct ModelPickerSection: View {
    let title: String
    @Binding var model: String
    let source: ModelCatalogSource
    let keyProvider: APIKeyProvider
    /// The shared key for `keyProvider` (read-only here).
    let apiKey: String
    let onOpenAPIKeys: (() -> Void)?
    var footnote: String?
    var catalog = ModelCatalog()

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
            if !hasKey {
                MissingKeyNotice(provider: keyProvider, onOpenAPIKeys: onOpenAPIKeys)
            }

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

            if hasKey {
                HStack {
                    Button(fetching ? "Loading models…" : "Refresh Model List") { Task { await loadModels() } }
                        .disabled(fetching)
                    if let fetchStatus {
                        Text(fetchStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let footnote {
                Text(footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        // A different provider has a different model list.
        .onChange(of: title) {
            fetchedModels = []
            fetchStatus = nil
            customModel = false
        }
        // Load the live list when shown and whenever the provider or key changes.
        .task(id: "\(title)|\(apiKey)") {
            guard hasKey else { return }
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
}

/// "Add your OpenAI key in API Keys" with a button that opens that tab.
struct MissingKeyNotice: View {
    let provider: APIKeyProvider
    let onOpenAPIKeys: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label("Add your \(provider.displayName) key in API Keys to use this.",
                  systemImage: "key.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Spacer()
            if let onOpenAPIKeys {
                Button("Open API Keys", action: onOpenAPIKeys)
                    .controlSize(.small)
            }
        }
    }
}

/// Collapsed "Advanced" section for settings few people change.
struct AdvancedSection<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var expanded = false

    var body: some View {
        Section {
            DisclosureGroup("Advanced", isExpanded: $expanded) {
                content
            }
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
            Label("Use your own API key with a plan", systemImage: "key.fill")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let onUpgrade {
                Button("See Plans\u{2026}", action: onUpgrade)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
