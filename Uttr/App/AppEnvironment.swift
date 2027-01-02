import Foundation
import OSLog

@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    /// Unit tests run inside the app. They must not touch the sign-in, settings,
    /// saved subscription, login item or servers of whoever runs them.
    static let isUnitTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    let appState = AppState()
    let configStore = AppEnvironment.makeConfigStore()
    let permissionService: PermissionChecking = RealPermissionService()
    let hotkeyService: HotkeyServiceProtocol = EventTapHotkeyService()
    let loginItemService: LoginItemManaging = SMAppServiceLoginItem()
    let settingsNavigator = SettingsNavigator()
    let updaterService: UpdaterServicing = AppEnvironment.isUnitTesting
        ? InactiveUpdater() : SparkleUpdaterService()
    let transcriptionCoordinator = TranscriptionCoordinator()
    let dictationMetrics = DictationMetrics()
    let paymentGateway: any PaymentGateway
    private let recorder = AVAudioEngineRecorder()
    private(set) var recordingIndicator: RecordingIndicatorController!
    private(set) var dictationController: DictationController!
    private let logger = Logger(subsystem: "com.uttr.app", category: "app")

    private static func makeConfigStore() -> ConfigurationStore {
        guard isUnitTesting else { return ConfigurationStore() }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("uttr-tests-\(UUID().uuidString)", isDirectory: true)
        return ConfigurationStore(
            configURL: directory.appendingPathComponent("config.json"), fileSystem: RealFileSystem())
    }

    private static func makePaymentGateway() -> EntitlementKitPaymentGateway {
        let config = PricingConfigLoader.load()
        let account = isUnitTesting ? SupabaseAccountService.isolated() : SupabaseAccountService()
        let minutes = isUnitTesting
            ? MinutesModel.offline(account: account, packs: config.minutePacks)
            : MinutesModel(
                account: account, tokens: account, packs: config.minutePacks,
                baseURL: SupabaseProject.minutesURL,
                headers: ["apikey": SupabaseProject.publishableKey],
                http: URLSessionHTTPRequester(), memory: .standard)
        let gateway = EntitlementKitPaymentGateway(pricingConfig: config, account: account, minutes: minutes)
        if !isUnitTesting {
            Task { await gateway.configure() }
        }
        return gateway
    }

    private init() {
        let gateway = Self.makePaymentGateway()
        self.paymentGateway = gateway

        configStore.load()
        recordingIndicator = RecordingIndicatorController(recorder: recorder)
        dictationController = DictationController(
            appState: appState,
            recorder: recorder,
            coordinator: transcriptionCoordinator,
            pasteService: PasteService(),
            metrics: dictationMetrics,
            localPolisherProvider: { [configStore] in
                let config = configStore.settings.localPolish
                guard config.enabled else { return nil }
                return RuleBasedTextPolisher(options: .init(config: config))
            },
            cloudPolisherProvider: { [configStore, gateway, transcriptionCoordinator] in
                guard gateway.subscriptionStatus.hasPremiumAccess else { return nil }
                // Minutes tidy the text on the server: never a second time here.
                guard !transcriptionCoordinator.lastTranscriptWasCleaned else { return nil }
                let config = configStore.settings.cloudPolish
                // Asked after transcription, so this is the engine that
                // produced the transcript about to be polished.
                guard config.applies(toTranscriptFrom: transcriptionCoordinator.lastTranscriptionEngineID) else {
                    Logger(subsystem: "com.uttr.app", category: "polish")
                        .info("AI Cleanup skipped: transcript came from cloud transcription")
                    return nil
                }
                return TextPolisherFactory.make(config: config)
            },
            aiProvider: { [configStore, gateway] in
                guard gateway.subscriptionStatus.hasPremiumAccess else { return nil }
                let config = configStore.settings.aiContent
                guard config.enabled else { return nil }
                return AIContentProviderFactory.make(config: config)
            },
            polishCoordinatorProvider: { [configStore] in
                PolishCoordinator(budgetMs: configStore.settings.cloudPolish.polishBudgetMs)
            }
        )
        wireTranscriptionCallbacks(gateway: gateway)
        wireMinutes(gateway.minutes)
        gateway.packs.onArrived = { [weak self] in self?.presentPurchase($0) }
        // Nothing below runs in the test host.
        guard !Self.isUnitTesting else { return }
        configureTranscription()
        Task { [recorder] in await recorder.prewarm() }
        startHotkeyService()
        reconcileLoginItem()
        appState.onStateChange = { [weak self] state in
            self?.recordingIndicator.stateChanged(state)
            self?.quietMoment.stateChanged()
            // Escape cancels any in-progress recording, held or toggled.
            self?.hotkeyService.setEscapeCancelArmed(state.isRecording)
        }
    }

    /// Plays a scripted run of the recording pill in the chosen style.
    /// Does nothing while a real dictation is in progress.
    func previewIndicator() {
        guard appState.dictationState == .idle else { return }
        recordingIndicator.preview()
    }

    /// Connects the transcription coordinator to the recording indicator and
    /// to cloud transcription (gated on Uttr Pro, re-checked per dictation).
    private func wireTranscriptionCallbacks(gateway: any PaymentGateway) {
        transcriptionCoordinator.onSourceChange = { [weak self] source in
            self?.recordingIndicator.sourceChanged(source)
        }
        transcriptionCoordinator.cloudTranscriberProvider = { [configStore, gateway, transcriptionCoordinator] in
            CloudRoute.transcriber(
                config: configStore.settings.cloudTranscription,
                mode: transcriptionCoordinator.dictationMode,
                hasPremiumAccess: gateway.subscriptionStatus.hasPremiumAccess,
                minutes: gateway.minutes)
        }
        transcriptionCoordinator.streamingSessionProvider = { [configStore, gateway] in
            CloudRoute.stream(
                config: configStore.settings.cloudTranscription,
                hasPremiumAccess: gateway.subscriptionStatus.hasPremiumAccess)
        }
    }

    private func wireMinutes(_ minutes: MinutesModel) {
        minutes.configStore = configStore
        minutes.onSelectionChanged = { [weak self] in self?.configureTranscription() }
        minutes.announce = { [weak self] problem in self?.announce(problem) }
        dictationController.onDictationFinished = { [weak minutes] in minutes?.announceIfNeeded() }
    }

    /// Alerts about purchases and minutes wait until nothing is being dictated.
    private lazy var quietMoment = QuietMoment(isBusy: { [appState] in
        switch appState.dictationState {
        case .recording, .transcribing, .polishing, .prompting, .pasting: true
        case .idle, .awaitingHotkey, .blocked: false
        }
    })

    func presentPurchase(_ outcome: RedemptionOutcome) {
        let minutes = paymentGateway.minutes
        quietMoment.run { PurchaseFeedback.present(outcome) { minutes.useMinutes() } }
    }

    private func announce(_ problem: MinutesModel.Problem) {
        let gateway = paymentGateway
        quietMoment.run {
            let message = MinutesNotice.message(for: problem.error, charged: problem.charged)
            let offered = gateway.minutes.isOffered ? gateway.minutes.packs : []
            guard let pack = MinutesNotice.present(message, packs: offered) else { return }
            Task { @MainActor in
                do {
                    _ = try await gateway.purchasePack(pack)
                } catch {
                    _ = MinutesNotice.present(
                        .init(title: "Couldn\u{2019}t open checkout", body: error.localizedDescription), packs: [])
                }
            }
        }
    }

    /// Applies the user's start-at-login choice to the system and persists it.
    /// Returns false when the system refused the change (setting is not saved
    /// so the toggle snaps back to reality).
    @discardableResult
    func applyStartAtLogin(_ enabled: Bool) -> Bool {
        do {
            try loginItemService.setEnabled(enabled)
        } catch {
            logger.error("Login item change failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        try? configStore.update { $0.startAtLogin = enabled }
        return true
    }

    /// At launch, bring the system registration in line with the stored
    /// setting. Registration can drift: rebuilds/moves can drop it, or the
    /// user may have removed the login item in System Settings.
    private func reconcileLoginItem() {
        let wanted = configStore.settings.startAtLogin
        guard loginItemService.isEnabled != wanted else { return }
        do {
            try loginItemService.setEnabled(wanted)
            logger.info("Reconciled login item to \(wanted, privacy: .public)")
        } catch {
            logger.error("Login item reconcile failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// (Re)applies engine/model selection. Called at launch and whenever the
    /// Transcription settings change. Preparation runs in the background and
    /// never blocks menu-bar launch (spec §8).
    func configureTranscription() {
        transcriptionCoordinator.configure(
            selection: configStore.settings.transcriptionEngine,
            whisperModel: configStore.settings.whisperModel
        )
    }

    func startHotkeyService() {
        let hotkey = Hotkey(
            keyCode: configStore.settings.hotkey.keyCode,
            modifiers: Set(configStore.settings.hotkey.modifiers)
        )

        hotkeyService.start(hotkey: hotkey) { [weak self] event in
            Task { @MainActor in
                self?.handleHotkeyEvent(event)
            }
        }
        applyAIHotkey()

        // The tap installs asynchronously and fails silently when Input
        // Monitoring is missing (every rebuild invalidates the grant,
        // ADR-006). Surface it in the menu bar instead of a dead hotkey.
        // The grant only applies after relaunch, so the blocked status is
        // accurate for this process's entire lifetime.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self else { return }
            if self.permissionService.inputMonitoringStatus() == .notGranted {
                self.appState.handle(.permissionBlocked(.inputMonitoring))
                self.logger.error("Input Monitoring not granted — hotkey inactive until granted + relaunch")
                DebugFileLog.append("app", "BLOCKED: Input Monitoring not granted — grant it and relaunch Uttr")
            }
        }
    }

    private func startRecording(mode: DictationMode) {
        if let blocker = checkPermissions() {
            appState.handle(.permissionBlocked(blocker))
            return
        }
        if appState.handle(.hotkeyDown) {
            dictationController.recordingStarted(mode: mode)
        }
    }

    private func perform(_ action: DictationTriggerPolicy.Action) {
        switch action {
        case .start(.aiContent):
            guard paymentGateway.subscriptionStatus.hasPremiumAccess else { return }
            guard configStore.settings.aiContent.enabled else { return }
            startRecording(mode: .aiContent)
        case .start(.dictation):
            startRecording(mode: .dictation)
        case .stop:
            if appState.handle(.hotkeyUp) {
                dictationController.recordingEnded()
            }
        case .ignore:
            break
        }
    }

    private func handleHotkeyEvent(_ event: HotkeyEvent) {
        switch event {
        case .hotkeyDown, .aiHotkeyDown, .hotkeyUp, .aiHotkeyUp:
            let action = DictationTriggerPolicy.action(
                for: event,
                trigger: configStore.settings.dictationTrigger,
                isRecording: appState.dictationState.isRecording)
            perform(action)

        case .escapePressed:
            if appState.handle(.escapePressed) {
                dictationController.recordingCancelled()
            }

        case .shortcutCaptured(let keyCode, let modifiers):
            try? configStore.update {
                $0.hotkey.keyCode = keyCode
                $0.hotkey.modifiers = Array(modifiers)
            }
            hotkeyService.updateHotkey(Hotkey(keyCode: keyCode, modifiers: modifiers))
            appState.handle(.hotkeyCaptureDone)
            logger.info("Hotkey rebound to keyCode \(keyCode)")

        case .shortcutCaptureRejected:
            appState.handle(.cancelHotkeyCapture)

        case .listenerStarted:
            // A late grant took effect: clear the "Input Monitoring
            // missing" state, but not a block for another permission.
            if appState.dictationState == .blocked(.inputMonitoring) {
                appState.handle(.permissionResolved)
                logger.info("Input Monitoring now active — hotkey listening")
            }
        }
    }

    /// Registers or clears the AI-content hotkey from current settings.
    /// Called at startup and whenever the AI Content settings change.
    func applyAIHotkey() {
        let config = configStore.settings.aiContent
        guard config.enabled else {
            hotkeyService.updateAIHotkey(nil)
            return
        }
        hotkeyService.updateAIHotkey(Hotkey(
            keyCode: config.hotkey.keyCode,
            modifiers: Set(config.hotkey.modifiers)
        ))
    }

    func checkPermissions() -> PermissionBlocker? {
        if permissionService.microphoneStatus() == .notGranted {
            return .microphone
        }
        if permissionService.accessibilityStatus() == .notGranted {
            return .accessibility
        }
        return nil
    }

    func beginShortcutCapture() {
        appState.handle(.beginHotkeyCapture)
        hotkeyService.beginCapture()
    }

    func cancelShortcutCapture() {
        hotkeyService.cancelCapture()
        appState.handle(.cancelHotkeyCapture)
    }
}

/// Stands in for Sparkle in the test host, which must not check for updates.
@MainActor
private final class InactiveUpdater: UpdaterServicing {
    var automaticallyChecksForUpdates = false
    let canCheckForUpdates = false
    let lastUpdateCheckDate: Date? = nil
    func checkForUpdates() {}
}
