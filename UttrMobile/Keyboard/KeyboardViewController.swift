import SwiftUI
import UIKit

/// The Uttr keyboard. Typing keys work without Full Access; dictation needs it.
final class KeyboardViewController: UIInputViewController {
    private let mic = WebMicCapture()
    private lazy var model = makeModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        // The recorder only works while it is in the view hierarchy.
        view.addSubview(mic.webView)
        let height = view.heightAnchor.constraint(equalToConstant: 272)
        height.priority = .init(999)
        let host = UIHostingController(rootView: KeyboardView(model: model) { height.constant = $0 })
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            height,
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // We have our own microphone, so iOS leaves its one out. It ignores this in viewDidLoad.
        hasDictationKey = true
        model.typing.showsGlobe = needsInputModeSwitchKey
        model.typing.appeared(traits)
        model.refresh()
        model.dictation.appeared()
        if hasFullAccess { DictationSettings().keyboardSeenAt = Date() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // iOS holds touches near the screen's edge back, which makes Q, A and P feel late.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        model.typing.fieldChanged(traits)
    }

    private var traits: FieldTraits {
        FieldTraits(
            capitalization: textDocumentProxy.autocapitalizationType ?? .sentences,
            keyboardType: textDocumentProxy.keyboardType ?? .default,
            returnKey: textDocumentProxy.returnKeyType ?? .default)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.typing.releaseAll()
        model.dictation.disappeared()
    }

    private func makeModel() -> KeyboardModel {
        let settings = DictationSettings()
        let loadSetup = { [weak self] in
            DictationSetup.load(
                hasFullAccess: self?.hasFullAccess ?? false, settings: settings, loadKeys: KeychainStore().allKeys)
        }
        let target = DictationTarget(
            insert: { [weak self] in self?.textDocumentProxy.insertText($0) },
            deleteBackward: { [weak self] in self?.textDocumentProxy.deleteBackward() },
            textBeforeCursor: { [weak self] in self?.textDocumentProxy.documentContextBeforeInput },
            documentID: { [weak self] in self?.textDocumentProxy.documentIdentifier })
        let uploader = RecordingUploader()
        let warmer = ConnectionWarmer()
        let services = DictationServices(
            loadSetup: loadSetup,
            store: { RecordingStore() },
            makeStream: { config, onWords in
                // Also opens the upload connection early, in case the stream fails or is off.
                if let url = CloudTranscriberFactory.make(config: config)?.warmUpURL { warmer.warm(url) }
                return StreamingTranscriberFactory.make(config: config, onWords: onWords)
            },
            upload: { try await uploader.transcribe($0, config: $1) },
            warmCleanup: { cleanup in
                // OpenAI's connection is already opened above when it transcribes.
                let host = cleanup.provider == .anthropic ? "api.anthropic.com" : "api.openai.com"
                if let url = URL(string: "https://\(host)/") { warmer.warm(url) }
            },
            didInsert: { settings.dictatedAt = Date() })
        return KeyboardModel(
            dictation: DictationController(mic: mic, services: services, target: target),
            target: target, settings: settings,
            loadReadiness: { loadSetup().readiness },
            nextKeyboard: { [weak self] in self?.advanceToNextInputMode() })
    }
}
