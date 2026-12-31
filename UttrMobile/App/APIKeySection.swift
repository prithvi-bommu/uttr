import SwiftUI

/// Enter, check and remove one provider's key. The saved key is never shown.
struct APIKeySection: View {
    let provider: APIKeyProvider
    let store: KeychainStore
    var catalog = ModelCatalog()
    let onChange: () -> Void

    @State private var draft = ""
    @State private var isSaved = false
    @State private var isChecking = false
    @State private var status: String?

    var body: some View {
        Section {
            if isSaved {
                Label("Key saved", systemImage: "checkmark.circle.fill")
                Button(isChecking ? "Checking\u{2026}" : "Check key", action: check).disabled(isChecking)
                Button("Remove key", role: .destructive) { save("") }
            } else {
                SecureField("Paste your \(provider.displayName) key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { save(draft) }
                Button("Save key") { save(draft) }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let url = provider.keysPageURL {
                    Link("Get a key", destination: url)
                }
            }
            if let status {
                Text(status).foregroundStyle(.secondary)
            }
        } header: {
            Text(provider.displayName)
        } footer: {
            Text(provider.mobileUse)
        }
        .onAppear(perform: load)
    }

    private func load() {
        do {
            isSaved = try !store.key(for: provider).isEmpty
        } catch {
            status = error.localizedDescription
        }
    }

    private func save(_ key: String) {
        do {
            try store.setKey(key, for: provider)
            draft = ""
            status = nil
            load()
            onChange()
            if isSaved { check() }
        } catch {
            status = error.localizedDescription
        }
    }

    /// Lists the provider's models: sends the key and nothing else.
    private func check() {
        isChecking = true
        status = nil
        Task {
            do {
                _ = try await catalog.fetch(provider.catalogSource, apiKey: store.key(for: provider))
                status = "\u{2713} Key works."
            } catch {
                status = error.localizedDescription
            }
            isChecking = false
        }
    }
}

extension APIKeyProvider {
    /// What the key does on iPhone.
    var mobileUse: String {
        switch self {
        case .openAI: "Turns speech into text, and can clean it up."
        case .meta: "Turns speech into text."
        case .anthropic: "Cleans up text only. You also need an OpenAI or Meta key to dictate."
        case .gemini: "Not used on iPhone."
        }
    }
}
