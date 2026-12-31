import Foundation
import Testing
@testable import UttrMobile

@MainActor
@Suite("Dictation options")
struct DictationOptionsTests {
    @Test("Finish when I pause: the ring fills after four quiet seconds, then it finishes")
    func finishOnPause() async throws {
        let rig = Rig()
        rig.finishOnPause = true
        rig.tap()
        // Thinking before speaking does not count as a pause.
        rig.mic.send(seconds: 5, amplitude: 0)
        #expect(rig.controller.phase == .listening)
        rig.mic.send(seconds: 1)
        rig.mic.send(seconds: 4, amplitude: 0)
        #expect(rig.controller.pauseProgress == 0)
        rig.mic.send(seconds: 0.5, amplitude: 0)
        #expect(abs(rig.controller.pauseProgress - 0.5) < 0.01)
        // Talking cancels it.
        rig.mic.send(seconds: 0.1)
        #expect(rig.controller.pauseProgress == 0)
        rig.mic.send(seconds: 4.9, amplitude: 0)
        #expect(rig.controller.phase == .listening)
        rig.mic.send(seconds: 0.2, amplitude: 0)
        #expect(rig.controller.phase == .transcribing)
        #expect(rig.controller.pauseProgress == 0)
        try await rig.settle()
        #expect(rig.text == "uploaded")
    }

    @Test("A pause does not finish while holding, or when the setting is off")
    func pauseIgnored() {
        let rig = Rig()
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.mic.send(seconds: 10, amplitude: 0)
        #expect(rig.controller.phase == .listening)
        rig.controller.cancel()

        rig.finishOnPause = true
        rig.controller.press()
        rig.mic.send(seconds: 1)
        rig.mic.send(seconds: 10, amplitude: 0)
        #expect(rig.controller.phase == .listening)
        #expect(rig.controller.pauseProgress == 0)
        rig.controller.cancel()
    }

    @Test("AI Cleanup inserts the tidied text")
    func cleanup() async throws {
        let rig = Rig()
        rig.cleanup = TextCleanup(provider: .openAI, keys: APIKeys(openAI: "k"))
        rig.cleanUp = { "clean " + $0 }
        try await rig.dictate()
        #expect(rig.text == "clean uploaded")
        #expect(rig.controller.notice == nil)
        #expect(!rig.controller.isCleaningUp)
    }

    @Test("Failed cleanup still inserts the words, and says so")
    func cleanupFails() async throws {
        let rig = Rig()
        rig.cleanup = TextCleanup(provider: .anthropic, keys: APIKeys())
        rig.cleanUp = { _ in throw TextCleanup.Problem.noKey }
        try await rig.dictate()
        #expect(rig.text == "uploaded")
        #expect(rig.controller.notice?.contains("no Anthropic key") == true)
        #expect(rig.store.unfinished() == nil)
    }

    @Test("X while cleaning up inserts nothing")
    func cancelCleanup() async throws {
        let rig = Rig()
        rig.cleanup = TextCleanup(provider: .openAI, keys: APIKeys(openAI: "k"))
        rig.cleanUp = { try? await Task.sleep(for: .milliseconds(60)); return $0 }
        rig.tap()
        rig.mic.send(seconds: 1)
        rig.tap()
        for _ in 0..<100 where !rig.controller.isCleaningUp { try await Task.sleep(for: .milliseconds(5)) }
        #expect(rig.controller.isCleaningUp)
        rig.controller.cancel()
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.text.isEmpty)
        #expect(rig.controller.phase == .idle)
        #expect(!rig.controller.isCleaningUp)
    }
}
