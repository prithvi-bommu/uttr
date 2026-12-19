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
