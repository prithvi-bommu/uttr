import AVFoundation
import SwiftUI

/// Status, setup steps, a place to try the keyboard, and API keys.
struct HomeView: View {
    var store = KeychainStore()
    var settings = DictationSettings()

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var readiness = DictationReadiness.needsKey(hasAnthropicKey: false)
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var trial = ""
    @State private var liveStreaming = true
    @State private var provider = CloudTranscriptionProvider.openAI
    @State private var canChooseProvider = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(readiness.title).font(.headline)
                    if let message = readiness.message {
                        Text(message).foregroundStyle(.secondary)
                    }
                    if case .needsConsent(let provider) = readiness {
                        Button("Allow") {
                            settings.consentedProvider = provider
                            refresh()
                        }
                    }
                }
                setup
                Section("Try the keyboard") {
                    TextField("Tap here, then hold the globe and pick Uttr", text: $trial, axis: .vertical)
                        .lineLimit(3...)
                }
                ForEach(APIKeyProvider.mobile, id: \.self) { provider in
                    APIKeySection(provider: provider, store: store, onChange: refresh)
                }
                transcription
                privacy
                Section {
                    Text(
                        "Keys are saved in this iPhone\u{2019}s Keychain and sent only to their own provider. "
                            + "Uttr has no server and never receives them. Use a key with a spending limit."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Uttr")
        }
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { refresh() }
    }

    @ViewBuilder private var setup: some View {
        Section("Set up") {
            switch microphone {
            case .granted:
                Label("Microphone allowed", systemImage: "checkmark.circle.fill")
            case .denied:
                Button("Microphone is off. Open Settings", systemImage: "mic.slash", action: openSettings)
            default:
                Button("Allow microphone", systemImage: "mic") {
                    Task {
                        _ = await AVAudioApplication.requestRecordPermission()
                        refresh()
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Button("Open Settings to add the keyboard", systemImage: "keyboard", action: openSettings)
                Text("Tap Keyboards, turn on Uttr, then turn on Allow Full Access.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var transcription: some View {
        Section {
            if canChooseProvider {
                Picker("Transcribe with", selection: $provider) {
                    Text(CloudTranscriptionProvider.openAI.displayName).tag(CloudTranscriptionProvider.openAI)
                    Text(CloudTranscriptionProvider.meta.displayName).tag(CloudTranscriptionProvider.meta)
                }
                .onChange(of: provider) {
                    settings.preferredProvider = provider
                    refresh()
                }
            }
            Toggle("Live streaming", isOn: $liveStreaming)
                .onChange(of: liveStreaming) { settings.liveStreaming = liveStreaming }
        } header: {
            Text("Transcription")
        } footer: {
            Text("Sends audio to OpenAI while you speak, so text arrives sooner. Off, or if it fails, "
                + "Uttr uploads the recording when you finish. Meta always uses upload.")
        }
    }

    private var privacy: some View {
        Section("Privacy") {
            Text(
                "When you dictate, Uttr sends your recording to the provider you choose, OpenAI or Meta, "
                    + "using your own API key. That provider\u{2019}s terms and privacy policy apply.\n\n"
                    + "Uttr has no server. We never receive your recordings, your text or your API keys.\n\n"
                    + "Uttr does not record or send what you type, and does not send the text already in the "
                    + "field. A recording is deleted from your iPhone once its text is inserted. If sending "
                    + "fails, it stays on your iPhone for up to one day so you can try again."
            )
            .font(.footnote)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func refresh() {
        microphone = AVAudioApplication.shared.recordPermission
        liveStreaming = settings.liveStreaming
        provider = settings.preferredProvider
        let keys = try? store.allKeys()
        canChooseProvider = keys.map { $0.hasKey(for: .openAI) && $0.hasKey(for: .meta) } ?? false
        readiness = DictationSetup.load(
            hasFullAccess: true, settings: settings, loadKeys: store.allKeys
        ).readiness
    }
}
