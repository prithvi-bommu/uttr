import Foundation
import Testing
@testable import Uttr

@Suite("Onboarding returns to the front after a grant")
struct OnboardingFocusTests {
    @Test("comes back only when the permission changes to granted")
    func onGrant() {
        #expect(OnboardingFocus.shouldReturnToSetup(previous: .notGranted, current: .granted))
        #expect(OnboardingFocus.shouldReturnToSetup(previous: .unknown, current: .granted))
    }

    @Test("never steals focus while the user is still in System Settings")
    func notWhileWaiting() {
        #expect(!OnboardingFocus.shouldReturnToSetup(previous: .notGranted, current: .notGranted))
        #expect(!OnboardingFocus.shouldReturnToSetup(previous: .notGranted, current: .unknown))
    }

    @Test("an already-granted permission does not trigger a jump")
    func alreadyGranted() {
        #expect(!OnboardingFocus.shouldReturnToSetup(previous: .granted, current: .granted))
    }

    @Test("the setup window is found by its scene id")
    @MainActor
    func windowMatch() {
        #expect(WindowFocus.identifierMatches("Uttr-AppWindow-onboarding-1", marker: "onboarding"))
        #expect(!WindowFocus.identifierMatches("com_apple_SwiftUI_Settings_window", marker: "onboarding"))
    }
}

@Suite("Paste permission guidance by macOS version")
struct PasteAccessGuidanceTests {
    private func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    @Test("macOS 27.3 and later use System & App Protection Override")
    func newPane() {
        #expect(PasteAccessGuidance.usesProtectionOverride(version(27, 3)))
        #expect(PasteAccessGuidance.usesProtectionOverride(version(27, 4)))
        #expect(PasteAccessGuidance.usesProtectionOverride(version(28, 0)))
    }

    @Test("earlier versions keep the Accessibility prompt")
    func oldPane() {
        #expect(!PasteAccessGuidance.usesProtectionOverride(version(27, 2)))
        #expect(!PasteAccessGuidance.usesProtectionOverride(version(26, 5)))
        #expect(!PasteAccessGuidance.usesProtectionOverride(version(15, 0)))
    }

    @Test("the steps tell users to pick Override, not Choose Apps")
    func steps() {
        #expect(PasteAccessGuidance.protectionOverrideSteps.contains { $0.contains("Override System Protections") })
    }
}

@Suite("Hotkey listener starting late")
@MainActor
struct ListenerStartedTests {
    @Test("a listener that starts late clears the Input Monitoring block")
    func clearsBlock() {
        let state = AppState()
        state.handle(.permissionBlocked(.inputMonitoring))
        #expect(state.dictationState == .blocked(.inputMonitoring))

        state.handle(.permissionResolved)
        #expect(state.dictationState == .idle)
    }

    @Test("the start notice is not treated as a key press")
    func notAKeyPress() {
        #expect(DictationTriggerPolicy.action(for: .listenerStarted, trigger: .holdToTalk, isRecording: false)
            == .ignore)
        #expect(DictationTriggerPolicy.action(for: .listenerStarted, trigger: .toggle, isRecording: true)
            == .ignore)
    }

    @Test("retries are frequent enough to feel immediate after a grant")
    func retryInterval() {
        #expect(EventTapHotkeyService.retryInterval <= 2)
    }
}
