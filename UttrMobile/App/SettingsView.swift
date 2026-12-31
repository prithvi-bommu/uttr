import SwiftUI

/// Keys, how dictation works, AI Cleanup and privacy.
struct SettingsView: View {
    let model: SetupModel
    let accounts: AccountModel
    let pro: ProModel

    private var settings: DictationSettings { model.settings }

    @State private var savedKeys: Set<APIKeyProvider> = []
    @State private var liveStreaming = true
    @State private var provider = CloudTranscriptionProvider.openAI
    @State private var canChooseProvider = false
    @State private var finishOnPause = false
    @State private var cleanupProvider = PolishProvider.none
    @State private var cleanupChoices: [PolishProvider] = []

    var body: some View {
        Form {
            account
            apiKeys
            dictation
            cleanup
            Section {
                NavigationLink { PrivacyView() } label: {
                    Label { Text("Privacy") } icon: { IconTile(symbol: "lock.fill", color: Theme.grayTile) }
                }
                Button(action: model.startOver) {
                    Label { Text("Run setup again") } icon: {
                        IconTile(symbol: "arrow.counterclockwise", color: Theme.grayTile)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Settings")
        .toolbarVisibility(.visible, for: .navigationBar)
        .onAppear(perform: refresh)
    }

    private var account: some View {
        Section {
            NavigationLink { AccountView(model: accounts) } label: {
                Label {
                    LabeledContent("Account", value: accounts.summary)
                } icon: {
                    IconTile(symbol: "person.fill", color: Theme.indigoTile)
                }
            }
            if pro.isAvailable {
                NavigationLink { ProView(model: pro, accounts: accounts) } label: {
                    Label {
                        LabeledContent("Uttr Pro", value: pro.summary)
                    } icon: {
                        IconTile(symbol: "star.fill", color: Theme.coralTile)
                    }
                }
            }
        }
    }

    private var apiKeys: some View {
        Section {
            ForEach(APIKeyProvider.mobile, id: \.self) { provider in
                NavigationLink {
                    Form { APIKeySection(provider: provider, store: model.store, onChange: refresh) }
                        .scrollContentBackground(.hidden)
                        .background(Theme.background)
                        .navigationTitle("\(provider.displayName) key")
                } label: {
                    Label {
                        LabeledContent(
                            provider.displayName, value: savedKeys.contains(provider) ? "Saved" : "Not added")
                    } icon: {
                        IconTile(symbol: "key.fill", color: Theme.indigoTile)
                    }
                }
            }
        } header: {
            Text("API keys")
        } footer: {
            Text(
                "Anthropic is for AI Cleanup only. Keys are saved in this iPhone\u{2019}s Keychain and sent only "
                    + "to their own provider. Uttr never receives them. Use a key with a "
                    + "spending limit.")
        }
    }

    private var dictation: some View {
        Section {
            if canChooseProvider {
                Picker(selection: $provider) {
                    Text(CloudTranscriptionProvider.openAI.displayName).tag(CloudTranscriptionProvider.openAI)
                    Text(CloudTranscriptionProvider.meta.displayName).tag(CloudTranscriptionProvider.meta)
                } label: {
                    Label { Text("Transcribe with") } icon: { IconTile(symbol: "text.bubble", color: Theme.coralTile) }
                }
                .onChange(of: provider) {
                    settings.preferredProvider = provider
                    refresh()
                }
            }
            Toggle(isOn: $liveStreaming) {
                Label { Text("Show words as I speak") } icon: { IconTile(symbol: "waveform", color: Theme.coralTile) }
            }
            .onChange(of: liveStreaming) { settings.liveStreaming = liveStreaming }
            Toggle(isOn: $finishOnPause) {
                Label { Text("Finish when I pause") } icon: { IconTile(symbol: "pause.fill", color: Theme.coralTile) }
            }
            .onChange(of: finishOnPause) { settings.finishOnPause = finishOnPause }
        } header: {
            Text("Dictation")
        } footer: {
            Text(
                "Showing words sends audio to OpenAI while you speak, so text also arrives sooner. Off, or if it "
                    + "fails, Uttr uploads the recording when you finish. Meta always uses upload.\n\n"
                    + "Finishing on a pause waits for 4 seconds of quiet, then fills a ring around the check mark for "
                    + "1 second. Keep talking to continue. Background noise can stop this from working, and very quiet "
                    + "speech can end it early.")
        }
    }

    private var cleanup: some View {
        Section {
            if cleanupChoices.isEmpty {
                Text("Add an OpenAI or Anthropic key to use AI Cleanup.").foregroundStyle(.secondary)
            } else {
                Picker(selection: $cleanupProvider) {
                    Text("Off").tag(PolishProvider.none)
                    ForEach(cleanupChoices, id: \.self) { Text($0.displayName).tag($0) }
                } label: {
                    Label { Text("Clean up with") } icon: { IconTile(symbol: "sparkles", color: Theme.indigoTile) }
                }
                .onChange(of: cleanupProvider) { settings.cleanupProvider = cleanupProvider }
            }
        } header: {
            Text("AI Cleanup")
        } footer: {
            Text("Removes filler words and fixes punctuation. The text, not the recording, is sent to the "
                + "provider you pick, using your own API key. This adds a short wait to every dictation. "
                + "If it fails or takes too long, your words are inserted as heard.")
        }
    }

    private func refresh() {
        model.refresh()
        liveStreaming = settings.liveStreaming
        provider = settings.preferredProvider
        let keys = try? model.store.allKeys()
        savedKeys = Set(APIKeyProvider.mobile.filter { keys?.hasKey(for: $0) ?? false })
        canChooseProvider = keys.map { $0.hasKey(for: .openAI) && $0.hasKey(for: .meta) } ?? false
        finishOnPause = settings.finishOnPause
        cleanupProvider = settings.cleanupProvider
        // Keep showing the current pick if its key is gone, so it can be changed.
        cleanupChoices = PolishProvider.mobile.filter { choice in
            choice == cleanupProvider || choice.keyProvider.map { keys?.hasKey(for: $0) ?? false } ?? false
        }
    }
}

struct PrivacyView: View {
    var body: some View {
        ScrollView {
            Text(
                "When you dictate, Uttr sends your recording to the provider you choose, OpenAI or Meta, "
                    + "using your own API key. That provider\u{2019}s terms and privacy policy apply. "
                    + "If you turn on AI Cleanup, the text is also sent to the provider you choose for that.\n\n"
                    + "We never receive your recordings, your text or your API keys.\n\n"
                    + "Uttr does not record or send what you type, and does not send the text already in the "
                    + "field. A recording is deleted from your iPhone once its text is inserted. If sending "
                    + "fails, it stays on your iPhone for up to one day so you can try again.\n\n"
                    + "The keyboard notes on this iPhone when it last opened and last inserted a dictation, so the "
                    + "app can tell that it works. It notes only the time.\n\n"
                    + "Signing in is optional. If you do, Supabase, the account service Uttr uses, stores your "
                    + "account ID, email address, how you sign in, and any name or picture Apple or Google sends. "
                    + "Your sign-in is kept in this iPhone\u{2019}s Keychain. You can delete your account in "
                    + "Settings, Account.\n\n"
                    + "Uttr uses RevenueCat to check for Uttr Pro. It stores your subscription and purchase dates "
                    + "under your account ID, or under a random ID if you are not signed in. Apple handles your "
                    + "payment, and we never see your card."
            )
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Privacy")
    }
}
