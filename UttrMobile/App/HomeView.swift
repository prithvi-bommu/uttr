import AVFoundation
import SwiftUI

/// Status, setup steps, a place to try the keyboard, and API keys.
struct HomeView: View {
    var store = KeychainStore()

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var readiness = DictationReadiness.needsKey(hasAnthropicKey: false)
    @State private var microphone = AVAudioApplication.shared.recordPermission
    @State private var trial = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(readiness.title).font(.headline)
                    if let message = readiness.message {
                        Text(message).foregroundStyle(.secondary)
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

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func refresh() {
        microphone = AVAudioApplication.shared.recordPermission
        readiness = .evaluate(hasFullAccess: true, loadKeys: store.allKeys)
    }
}
