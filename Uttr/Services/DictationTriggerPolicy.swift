import Foundation

/// What a dictation hotkey press or release should do, given the trigger
/// mode. Pure, so hold-to-talk and toggle behavior are unit-testable.
enum DictationTriggerPolicy {
    enum Action: Equatable {
        case start(DictationMode)
        case stop
        case ignore
    }

    static func action(for event: HotkeyEvent, trigger: DictationTrigger, isRecording: Bool) -> Action {
        switch (event, trigger) {
        case (.hotkeyDown, .holdToTalk):
            return .start(.dictation)
        case (.aiHotkeyDown, .holdToTalk):
            return .start(.aiContent)
        case (.hotkeyUp, .holdToTalk), (.aiHotkeyUp, .holdToTalk):
            return .stop
        // Toggle: a press starts, the next press (either hotkey) stops;
        // releases are ignored so recording continues hands-free.
        case (.hotkeyDown, .toggle):
            return isRecording ? .stop : .start(.dictation)
        case (.aiHotkeyDown, .toggle):
            return isRecording ? .stop : .start(.aiContent)
        default:
            return .ignore
        }
    }
}
