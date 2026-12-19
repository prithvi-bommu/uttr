import Foundation
import Testing
@testable import Uttr

// MARK: - ClipboardRestoreService

@Suite("ClipboardRestoreService")
@MainActor
struct ClipboardRestoreServiceTests {

    @Test("snapshot captures prior plain text")
    func snapshotCapturesText() {
        let pasteboard = MockPasteboard(initialText: "prior content")
        let service = ClipboardRestoreService(pasteboard: pasteboard)

        let snapshot = service.snapshot()

        #expect(snapshot.text == "prior content")
        #expect(snapshot.hadText)
    }

    @Test("snapshot of empty/non-text pasteboard captures nil")
    func snapshotCapturesNil() {
        let pasteboard = MockPasteboard(initialText: nil)
        let service = ClipboardRestoreService(pasteboard: pasteboard)

        let snapshot = service.snapshot()

        #expect(snapshot.text == nil)
        #expect(!snapshot.hadText)
    }

    @Test("restore writes prior text back when change count is still ours")
    func restoreWhenSafe() {
        let pasteboard = MockPasteboard(initialText: "prior")
        let service = ClipboardRestoreService(pasteboard: pasteboard)
        let snapshot = service.snapshot()
        let ourCount = service.write("transcript")

        let outcome = service.restoreIfSafe(snapshot, expectedChangeCount: ourCount)

        #expect(outcome == .restored)
        #expect(pasteboard.string() == "prior")
    }

    @Test("restore is skipped when another app changed the clipboard")
    func restoreSkippedOnExternalChange() {
        let pasteboard = MockPasteboard(initialText: "prior")
        let service = ClipboardRestoreService(pasteboard: pasteboard)
        let snapshot = service.snapshot()
        let ourCount = service.write("transcript")

        pasteboard.simulateExternalWrite("another app's content")

        let outcome = service.restoreIfSafe(snapshot, expectedChangeCount: ourCount)

        #expect(outcome == .skippedClipboardChanged)
        #expect(pasteboard.string() == "another app's content")
    }

    @Test("restore is skipped when the prior clipboard was empty or non-text")
    func restoreSkippedWithoutPriorText() {
        let pasteboard = MockPasteboard(initialText: nil)
        let service = ClipboardRestoreService(pasteboard: pasteboard)
        let snapshot = service.snapshot()
        let ourCount = service.write("transcript")

        let outcome = service.restoreIfSafe(snapshot, expectedChangeCount: ourCount)

        #expect(outcome == .skippedNoPriorText)
        // Transcript stays on the pasteboard — we never write non-text back.
        #expect(pasteboard.string() == "transcript")
    }
}

// MARK: - PasteService

@Suite("PasteService")
@MainActor
struct PasteServiceTests {

    struct Harness {
        let pasteboard: MockPasteboard
        let keyboard: MockKeyboardPoster
        let clock: MockDictationClock
        let service: PasteService
    }

    @MainActor
    private func makeHarness(priorClipboard: String?) -> Harness {
        let pasteboard = MockPasteboard(initialText: priorClipboard)
        let keyboard = MockKeyboardPoster()
        let clock = MockDictationClock()
        let service = PasteService(
            clipboard: ClipboardRestoreService(pasteboard: pasteboard),
            keyboard: keyboard,
            clock: clock
        )
        return Harness(
            pasteboard: pasteboard, keyboard: keyboard, clock: clock, service: service
        )
    }

    /// Drives the two suspended clock sleeps (50 ms propagation, 400 ms
    /// restore delay) and returns the paste result.
    @MainActor
    private func runPaste(
        _ harness: Harness,
        text: String,
        betweenSleeps: @MainActor () -> Void = {}
    ) async -> Bool {
        let task = Task { await harness.service.paste(text) }

        await waitUntil { harness.clock.sleepCount == 1 }
        #expect(harness.clock.sleepCount == 1)
        harness.clock.fire()

        // paste() returns right after Command-V; the restore waits 400 ms
        // in the background. A posting failure schedules no restore.
        let result = await task.value
        if harness.keyboard.succeed {
            await waitUntil { harness.clock.sleepCount == 2 }
            #expect(harness.clock.sleepCount == 2)
            betweenSleeps()
            harness.clock.fire()
            await harness.service.finishPendingRestore()
        }
        return result
    }

    @Test("happy path: transcript pasted, prior text clipboard restored")
    func happyPathRestoresClipboard() async {
        let harness = makeHarness(priorClipboard: "prior clipboard")

        let result = await runPaste(harness, text: "the transcript")

        #expect(result)
        #expect(harness.keyboard.postCount == 1)
        #expect(harness.pasteboard.string() == "prior clipboard")
        #expect(harness.pasteboard.setStringCalls == ["the transcript", "prior clipboard"])
        #expect(harness.clock.requestedDurations == [
            PasteService.pasteboardPropagationDelay,
            PasteService.clipboardRestoreDelay
        ])
    }

    @Test("transcript is on the pasteboard before Command-V is posted")
    func transcriptWrittenBeforePost() async {
        let harness = makeHarness(priorClipboard: "prior")
        var clipboardAtPostTime: String?
        harness.keyboard.onPost = { clipboardAtPostTime = harness.pasteboard.string() }

        let result = await runPaste(harness, text: "the transcript")

        #expect(result)
        #expect(clipboardAtPostTime == "the transcript")
    }

    @Test("race: clipboard changed by another app during the wait is never overwritten")
    func externalClipboardChangeIsNotOverwritten() async {
        let harness = makeHarness(priorClipboard: "prior")

        let result = await runPaste(harness, text: "the transcript") {
            harness.pasteboard.simulateExternalWrite("someone else's copy")
        }

        #expect(result)
        #expect(harness.pasteboard.string() == "someone else's copy")
        // Exactly one write from us — the transcript; no restore write.
        #expect(harness.pasteboard.setStringCalls == ["the transcript"])
    }

    @Test("non-text/empty prior clipboard: no restoration attempted, transcript remains")
    func nonTextClipboardIsNotRestored() async {
        let harness = makeHarness(priorClipboard: nil)

        let result = await runPaste(harness, text: "the transcript")

        #expect(result)
        #expect(harness.pasteboard.string() == "the transcript")
        #expect(harness.pasteboard.setStringCalls == ["the transcript"])
    }

    @Test("paste returns before the clipboard restore, so the next dictation is not held up")
    func returnsBeforeRestore() async {
        let harness = makeHarness(priorClipboard: "prior")
        let task = Task { await harness.service.paste("the transcript") }
        await waitUntil { harness.clock.sleepCount == 1 }
        harness.clock.fire()

        #expect(await task.value)
        // Command-V posted and paste() returned while the restore still waits.
        #expect(harness.keyboard.postCount == 1)
        #expect(harness.pasteboard.string() == "the transcript")

        await waitUntil { harness.clock.sleepCount == 2 }
        harness.clock.fire()
        await harness.service.finishPendingRestore()
        #expect(harness.pasteboard.string() == "prior")
    }

    @Test("a second paste during the restore wait still brings back the original clipboard")
    func backToBackPastesRestoreOriginal() async {
        let harness = makeHarness(priorClipboard: "original")

        let first = Task { await harness.service.paste("first") }
        await waitUntil { harness.clock.sleepCount == 1 }
        harness.clock.fire()
        #expect(await first.value)
        await waitUntil { harness.clock.sleepCount == 2 }   // first restore now waiting

        let second = Task { await harness.service.paste("second") }
        await waitUntil { harness.clock.sleepCount == 3 }
        harness.clock.fire()                                // wakes the (cancelled) first restore too
        #expect(await second.value)
        await waitUntil { harness.clock.sleepCount == 4 }
        harness.clock.fire()
        await harness.service.finishPendingRestore()

        #expect(harness.keyboard.postCount == 2)
        #expect(harness.pasteboard.string() == "original")
        // The last write is the original clipboard, never the first transcript.
        #expect(harness.pasteboard.setStringCalls.last == "original")
    }

    @Test("posting failure: returns false and leaves transcript on clipboard")
    func postFailureLeavesTextOnClipboard() async {
        let harness = makeHarness(priorClipboard: "prior")
        harness.keyboard.succeed = false

        let result = await runPaste(harness, text: "the transcript")

        #expect(!result)
        #expect(harness.keyboard.postCount == 1)
        // Transcript stays for manual Command-V; prior text is NOT restored.
        #expect(harness.pasteboard.string() == "the transcript")
        // Only the 50 ms propagation wait happened — no 400 ms restore wait.
        #expect(harness.clock.requestedDurations == [PasteService.pasteboardPropagationDelay])
    }

    @Test("paste failure routes AppState to idle with pasteFailedText set")
    func pasteFailureUpdatesAppState() {
        let appState = AppState()
        appState.handle(.hotkeyDown)
        appState.handle(.hotkeyUp)
        appState.handle(.transcriptionCompleted("the transcript"))
        appState.handle(.polishFailed)

        appState.handle(.pasteFailed)

        #expect(appState.dictationState == .idle)
        #expect(appState.pasteFailedText == "the transcript")
    }
}
