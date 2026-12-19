import Foundation
import Testing
@testable import Uttr

@Suite("RecordingIndicator")
@MainActor
struct RecordingIndicatorTests {

    @Test("AppState invokes onStateChange for accepted transitions only")
    func stateHookFires() {
        let appState = AppState()
        var seen: [DictationState] = []
        appState.onStateChange = { seen.append($0) }

        appState.handle(.hotkeyDown)         // idle -> recording (accepted)
        appState.handle(.hotkeyDown)         // recording -> recording (rejected)
        appState.handle(.hotkeyUp)           // recording -> transcribing (accepted)
        appState.handle(.transcriptionFailed) // transcribing -> idle (accepted)

        #expect(seen.count == 3)
        #expect(seen[0].isRecording)
        #expect(seen[1] == .transcribing)
        #expect(seen[2] == .idle)
    }

    @Test("mock recorder reports zero level by default (protocol extension)")
    func defaultLevel() async {
        let recorder = MockAudioRecorder()
        let level = await recorder.currentAudioLevel()
        #expect(level == 0)
    }
}
