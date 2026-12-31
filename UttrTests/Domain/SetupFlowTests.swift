import Foundation
import Testing

@testable import Uttr

private let allGranted = PermissionSnapshot(microphone: .granted, accessibility: .granted, inputMonitoring: .granted)
private let noneGranted = PermissionSnapshot()

private func granted(without missing: SetupPermission...) -> PermissionSnapshot {
    var snapshot = allGranted
    for permission in missing {
        switch permission {
        case .microphone: snapshot.microphone = .notGranted
        case .accessibility: snapshot.accessibility = .notGranted
        case .inputMonitoring: snapshot.inputMonitoring = .notGranted
        }
    }
    return snapshot
}

@Suite("Setup flow")
struct SetupFlowTests {
    @Test func freshRunShowsEveryStepWithInputMonitoringLastOfThePermissions() {
        let flow = SetupFlow(hasCompletedOnboarding: false, permissions: noneGranted)
        #expect(flow.mode == .firstRun)
        #expect(flow.steps == [
            .welcome, .microphone, .accessibility, .inputMonitoring, .shortcut, .tryIt, .done,
        ])
        #expect(flow.startStep(saved: nil, permissions: noneGranted) == .welcome)
        #expect(flow.number(of: .welcome) == 1)
        #expect(flow.number(of: .done) == flow.count)
        #expect(flow.count == 7)
    }

    @Test func returningWithOneMissingShowsOnlyThat() {
        let flow = SetupFlow(hasCompletedOnboarding: true, permissions: granted(without: .accessibility))
        #expect(flow.mode == .returning)
        #expect(flow.steps == [.reauthorize, .accessibility, .done])
        #expect(flow.number(of: .accessibility) == 2)
        #expect(flow.count == 3)
    }

    @Test func returningWithSeveralMissingKeepsSetupOrder() {
        let permissions = granted(without: .inputMonitoring, .microphone)
        let flow = SetupFlow(hasCompletedOnboarding: true, permissions: permissions)
        #expect(flow.steps == [.reauthorize, .microphone, .inputMonitoring, .done])
        #expect(flow.startStep(saved: .tryIt, permissions: permissions) == .reauthorize)
    }

    @Test func nextAndBackStopAtTheEnds() {
        let flow = SetupFlow(hasCompletedOnboarding: false, permissions: noneGranted)
        #expect(flow.step(after: .welcome) == .microphone)
        #expect(flow.step(before: .welcome) == .welcome)
        #expect(flow.step(after: .done) == .done)
        #expect(flow.step(before: .done) == .tryIt)
    }

    @Test(arguments: [
        // Saved step, permissions after relaunch, where to resume.
        (OnboardingStep.inputMonitoring, allGranted, OnboardingStep.shortcut),
        (.inputMonitoring, granted(without: .inputMonitoring), .inputMonitoring),
        (.inputMonitoring, granted(without: .accessibility), .accessibility),
        (.microphone, granted(without: .inputMonitoring), .inputMonitoring),
        (.accessibility, granted(without: .accessibility, .inputMonitoring), .accessibility),
        (.tryIt, allGranted, .tryIt),
        (.tryIt, granted(without: .microphone), .microphone),
        (.shortcut, allGranted, .shortcut),
        (.done, allGranted, .done),
        (.welcome, allGranted, .welcome),
        (.reauthorize, allGranted, .welcome),
    ])
    func resumesAtTheFirstUnfinishedStep(
        saved: OnboardingStep, permissions: PermissionSnapshot, expected: OnboardingStep
    ) {
        let flow = SetupFlow(hasCompletedOnboarding: false, permissions: permissions)
        #expect(flow.startStep(saved: saved, permissions: permissions) == expected)
    }

    @Test func missingPermissionsDriveTheDoneScreen() {
        #expect(allGranted.missing.isEmpty)
        #expect(noneGranted.missing == [.microphone, .accessibility, .inputMonitoring])
        #expect(granted(without: .inputMonitoring).missing == [.inputMonitoring])
        var neverAsked = allGranted
        neverAsked.microphone = .unknown
        #expect(neverAsked.missing == [.microphone])
    }

    @Test func fixAddsAPermissionRevokedDuringSetup() {
        var flow = SetupFlow(hasCompletedOnboarding: true, permissions: granted(without: .inputMonitoring))
        flow.include(.microphone)
        flow.include(.microphone)
        #expect(flow.steps == [.reauthorize, .microphone, .inputMonitoring, .done])
    }

    @Test func privacyTextFollowsTheTranscriptionSetting() {
        var settings = UttrSettings()
        #expect(AudioPrivacy(settings: settings) == .onDevice)
        #expect(AudioPrivacy(settings: settings).sentence.contains("never leaves"))

        settings.transcriptionEngine = .cloud
        settings.cloudTranscription.provider = .gemini
        let cloud = AudioPrivacy(settings: settings)
        #expect(cloud == .cloud(provider: "Gemini"))
        #expect(cloud.sentence.contains("sent to Gemini"))
        #expect(!cloud.sentence.contains("never"))

        let alert = PermissionAlertInfo(blocker: .microphone, audioPrivacy: cloud)
        #expect(alert.message.contains("sent to Gemini"))
        #expect(!alert.message.contains("never"))
    }

    @Test func savedStepRoundTripsAndDecodesTolerantly() throws {
        var settings = UttrSettings()
        settings.onboardingStep = .inputMonitoring
        let decoder = JSONDecoder()
        let data = try JSONEncoder().encode(settings)
        #expect(try decoder.decode(UttrSettings.self, from: data).onboardingStep == .inputMonitoring)

        let old = try decoder.decode(UttrSettings.self, from: Data(#"{"hasCompletedOnboarding":true}"#.utf8))
        #expect(old.onboardingStep == nil)
        #expect(old.hasCompletedOnboarding)

        let unknown = try decoder.decode(
            UttrSettings.self,
            from: Data(#"{"onboardingStep":"fromTheFuture","whisperModel":"base.en"}"#.utf8))
        #expect(unknown.onboardingStep == nil)
        #expect(unknown.whisperModel == "base.en")
    }
}

@Suite("Try it now")
@MainActor
struct TryItStatusTests {
    private func status(
        text: String = "", transcript: String? = nil, state: DictationState = .idle,
        failure: DictationFailure? = nil, model: ModelPreparationState = .ready
    ) -> TryItStatus {
        .current(text: text, transcript: transcript, state: state, failure: failure, model: model)
    }

    @Test func succeedsOnlyWhenTheDictatedTextArrives() {
        #expect(status(text: "Hello there. ", transcript: "Hello there.") == .succeeded)
        #expect(status(text: "typed by hand") == .ready)
        #expect(status(text: "typed by hand", transcript: "Hello") == .ready)
    }

    @Test func reportsPreparationAndFailures() {
        #expect(status(model: .preparing) == .preparingModel)
        #expect(status(model: .failed("no disk space")).message.contains("no disk space"))
        #expect(status(failure: .noAudio) == .failed(.noAudio))
        #expect(status(state: .transcribing) == .busy("Transcribing…"))
    }

    @Test func appStateRemembersWhyADictationFailed() {
        let state = AppState()
        state.handle(.hotkeyDown)
        state.handle(.hotkeyUp)
        state.handle(.transcriptionFailed)
        #expect(state.lastFailure == .transcription)
        state.handle(.hotkeyDown)
        #expect(state.lastFailure == nil)
    }
}

@Suite("Setup notices")
@MainActor
struct SetupNoticeTests {
    @Test(arguments: [
        (PermissionBlocker.microphone, BlockResolution.clear),
        (.accessibility, .clear),
        (.inputMonitoring, .needsRelaunch),
    ])
    func grantedBlockers(blocker: PermissionBlocker, expected: BlockResolution) {
        #expect(BlockResolution(blocker: blocker, permissions: allGranted) == expected)
    }

    @Test(arguments: [PermissionBlocker.microphone, .accessibility, .inputMonitoring])
    func missingBlockersStay(blocker: PermissionBlocker) {
        #expect(BlockResolution(blocker: blocker, permissions: noneGranted) == .keep)
    }

    @Test func tryItAsksForARelaunchWhileTheListenerIsDown() {
        let status = TryItStatus.current(
            text: "", transcript: nil, state: .blocked(.inputMonitoring), failure: nil, model: .ready)
        #expect(status == .needsRelaunch)
        #expect(status.message.contains("quit and reopen Uttr"))
        #expect(BlockResolution(state: .idle, permissions: allGranted) == nil)
    }

    @Test func returningWordingDependsOnWhetherSetupWasSkipped() {
        let finished = ReauthorizeText(setupIncomplete: false)
        #expect(finished.title == "macOS needs you to re-allow Uttr")
        #expect(finished.detail.contains("after an update"))

        let skipped = ReauthorizeText(setupIncomplete: true)
        #expect(skipped.title == "Uttr still needs your permission")
        #expect(!skipped.detail.contains("update"))
    }

    @Test func skippedFlagDecodesTolerantlyAndClearsOnceAllGranted() throws {
        let old = try JSONDecoder().decode(
            UttrSettings.self, from: Data(#"{"hasCompletedOnboarding":true}"#.utf8))
        #expect(!old.setupIncomplete)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("config.json")
        let store = ConfigurationStore(configURL: url, fileSystem: RealFileSystem())
        try store.update { $0.setupIncomplete = true }
        store.noteMissingPermissions([.microphone])
        #expect(store.settings.setupIncomplete)
        let reloaded = ConfigurationStore(configURL: url, fileSystem: RealFileSystem())
        reloaded.load()
        #expect(reloaded.settings.setupIncomplete)
        reloaded.noteMissingPermissions([])
        #expect(!reloaded.settings.setupIncomplete)
    }
}
