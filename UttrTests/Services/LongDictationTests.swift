import CoreGraphics
import Foundation
import Testing
@testable import Uttr

@Suite("DictationTriggerPolicy")
struct DictationTriggerPolicyTests {
    @Test("hold to talk: press starts, release stops")
    func holdToTalk() {
        #expect(DictationTriggerPolicy.action(for: .hotkeyDown, trigger: .holdToTalk, isRecording: false)
            == .start(.dictation))
        #expect(DictationTriggerPolicy.action(for: .hotkeyUp, trigger: .holdToTalk, isRecording: true) == .stop)
        #expect(DictationTriggerPolicy.action(for: .aiHotkeyDown, trigger: .holdToTalk, isRecording: false)
            == .start(.aiContent))
        #expect(DictationTriggerPolicy.action(for: .aiHotkeyUp, trigger: .holdToTalk, isRecording: true) == .stop)
    }

    @Test("toggle: first press starts, release is ignored, next press stops")
    func toggle() {
        #expect(DictationTriggerPolicy.action(for: .hotkeyDown, trigger: .toggle, isRecording: false)
            == .start(.dictation))
        #expect(DictationTriggerPolicy.action(for: .hotkeyUp, trigger: .toggle, isRecording: true) == .ignore)
        #expect(DictationTriggerPolicy.action(for: .hotkeyDown, trigger: .toggle, isRecording: true) == .stop)
    }

    @Test("toggle: the AI hotkey starts AI mode and either hotkey stops")
    func toggleAI() {
        #expect(DictationTriggerPolicy.action(for: .aiHotkeyDown, trigger: .toggle, isRecording: false)
            == .start(.aiContent))
        #expect(DictationTriggerPolicy.action(for: .aiHotkeyUp, trigger: .toggle, isRecording: true) == .ignore)
        #expect(DictationTriggerPolicy.action(for: .hotkeyDown, trigger: .toggle, isRecording: true) == .stop)
    }

    @Test("non-dictation events are ignored")
    func otherEvents() {
        #expect(DictationTriggerPolicy.action(for: .escapePressed, trigger: .toggle, isRecording: true) == .ignore)
    }
}

@Suite("Escape cancel in toggle mode")
struct EscapeArmedTests {
    private let ctrlOpt: CGEventFlags = [.maskControl, .maskAlternate]
    private let escape = KeyEventInput(kind: .keyDown, keyCode: 53, flags: [])

    @Test("escape cancels a toggled recording after the hotkey was released")
    func escapeAfterRelease() {
        var processor = HotkeyEventProcessor(hotkey: .default)
        _ = processor.process(KeyEventInput(kind: .keyDown, keyCode: 49, flags: ctrlOpt))
        _ = processor.process(KeyEventInput(kind: .keyUp, keyCode: 49, flags: ctrlOpt))
        processor.setEscapeCancelArmed(true)

        #expect(processor.process(escape) == .emit(.escapePressed, swallow: true))
        #expect(!processor.isEscapeCancelArmed)
        // A second Escape, with nothing recording, reaches the focused app.
        #expect(processor.process(escape) == .pass)
    }

    @Test("escape passes through when not recording")
    func escapeWhenIdle() {
        var processor = HotkeyEventProcessor(hotkey: .default)
        #expect(processor.process(escape) == .pass)
    }

    @Test("bare Fn: escape cancels a toggled recording")
    func escapeWithFn() {
        var processor = HotkeyEventProcessor(hotkey: Hotkey(keyCode: Hotkey.fnGlobeKeyCode, modifiers: []))
        #expect(processor.process(KeyEventInput(kind: .flagsChanged, keyCode: 63, flags: .maskSecondaryFn))
            == .emit(.hotkeyDown, swallow: false))
        #expect(processor.process(KeyEventInput(kind: .flagsChanged, keyCode: 63, flags: []))
            == .emit(.hotkeyUp, swallow: false))
        processor.setEscapeCancelArmed(true)

        #expect(processor.process(escape) == .emit(.escapePressed, swallow: true))
    }
}

@Suite("CloudAudioChunker")
struct CloudAudioChunkerTests {
    /// Loud audio with silent 100 ms gaps at the given second marks.
    private func audio(seconds: Double, rate: Double = 100, silentAt gaps: [Double]) -> CapturedAudio {
        var samples = [Float](repeating: 0.5, count: Int(seconds * rate))
        for gap in gaps {
            let start = Int(gap * rate)
            for index in start..<min(samples.count, start + Int(0.1 * rate)) { samples[index] = 0 }
        }
        return CapturedAudio(samples: samples, sampleRate: rate)
    }

    @Test("clips up to the chunk length are sent as one request")
    func shortClip() {
        let clip = audio(seconds: 300, silentAt: [])
        #expect(CloudAudioChunker.split(clip).count == 1)
    }

    @Test("long clips are cut at a pause near the boundary and lose no samples")
    func cutsAtPause() {
        // 10-minute clip with pauses at 296 s and 593 s.
        let clip = audio(seconds: 600, silentAt: [296, 593])
        let chunks = CloudAudioChunker.split(clip)

        #expect(chunks.count == 3)
        #expect(chunks.map(\.samples.count).reduce(0, +) == clip.samples.count)
        #expect(abs(chunks[0].duration - 296.05) < 0.02)       // cut inside the 296 s pause
        #expect(chunks.allSatisfy { $0.duration <= CloudAudioChunker.maxChunkDuration })
    }

    @Test("with no pause, the cut falls back to the hard limit")
    func noPause() {
        let chunks = CloudAudioChunker.split(audio(seconds: 400, silentAt: []))
        #expect(chunks.count == 2)
        #expect(chunks.allSatisfy { $0.duration <= CloudAudioChunker.maxChunkDuration })
    }

    /// 650 s clip whose three regions (split by pauses at 298 s and 597 s)
    /// have amplitudes 0.1, 0.2, 0.3 so a chunk can tell which one it is.
    private func markedClip() -> CapturedAudio {
        var clip = audio(seconds: 650, silentAt: [298, 597])
        var samples = clip.samples
        for index in samples.indices where samples[index] != 0 {
            let seconds = Double(index) / clip.sampleRate
            samples[index] = seconds < 298 ? 0.1 : (seconds < 597 ? 0.2 : 0.3)
        }
        clip = CapturedAudio(samples: samples, sampleRate: clip.sampleRate)
        return clip
    }

    @Test("chunks are transcribed and joined in order")
    func joinsInOrder() async throws {
        let transcriber = EchoChunkTranscriber()
        let clip = markedClip()

        let text = try await CloudAudioChunker.transcribe(clip, using: transcriber)

        #expect(text == "part-0 part-1 part-2")
    }

    @Test("a failed chunk fails the whole transcription")
    func chunkFailure() async {
        let transcriber = EchoChunkTranscriber(failOnChunk: 1)
        await #expect(throws: CloudTranscriptionError.self) {
            _ = try await CloudAudioChunker.transcribe(markedClip(), using: transcriber)
        }
    }
}

/// Returns "part-N", where N comes from the chunk's first non-silent
/// amplitude (0.1, 0.2, 0.3 → 0, 1, 2; see `markedClip`).
private struct EchoChunkTranscriber: CloudSpeechTranscribing {
    var failOnChunk: Int?
    var providerName: String { "Echo" }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        let marker = audio.samples.first { $0 != 0 } ?? 0
        let index = Int((marker * 10).rounded()) - 1
        if index == failOnChunk { throw CloudTranscriptionError.requestFailed(status: 500) }
        return "part-\(index)"
    }
}

@Suite("Dictation trigger setting")
struct DictationTriggerSettingTests {
    @Test("older configs default to hold to talk; toggle round-trips")
    func decoding() throws {
        let legacy = try JSONDecoder().decode(UttrSettings.self, from: Data(#"{"schemaVersion": 1}"#.utf8))
        #expect(legacy.dictationTrigger == .holdToTalk)

        var settings = UttrSettings()
        settings.dictationTrigger = .toggle
        let decoded = try JSONDecoder().decode(UttrSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.dictationTrigger == .toggle)
    }

    @Test("the recording cap is 10 minutes")
    func cap() {
        #expect(AudioPolicy.maximumDuration == 600)
    }
}
