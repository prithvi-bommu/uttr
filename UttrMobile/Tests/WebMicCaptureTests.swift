#if !targetEnvironment(simulator)
import Foundation
import Testing
import UIKit
@testable import UttrMobile

/// Real iPhone only: CI simulators have no dependable audio. Uses a tone, not
/// the microphone.
@MainActor
@Suite("WebMicCapture", .serialized)
struct WebMicCaptureTests {
    private static let tone = """
    (async () => { const c = new AudioContext(); await c.resume();
      const o = c.createOscillator(), d = c.createMediaStreamDestination();
      o.frequency.value = 440; o.connect(d); o.start(); return d.stream; })()
    """

    @Test("Delivers a 440 Hz tone at 24 kHz, stops, and lets go when the keyboard freezes", .timeLimit(.minutes(1)))
    func recordsAndStops() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let mic = WebMicCapture(sourceOverride: Self.tone)
        try #require(scene.windows.first).addSubview(mic.webView)
        defer { mic.webView.removeFromSuperview() }
        var pcm = Data()
        var ended = false
        mic.onEvent = { event in
            switch event {
            case .audio(let data): pcm.append(data)
            case .ended: ended = true
            case .failed(let failure): Issue.record("\(failure)")
            case .started: break
            }
        }
        mic.start()
        try await wait { pcm.count >= 96_000 }
        mic.stop()
        let count = pcm.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(pcm.count == count)
        let voiced = DictationController.samples(pcm).drop { abs($0) < 0.003 }
        let crossings = zip(voiced, voiced.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(Double(crossings) / (Double(voiced.count) / 24_000) - 440) < 8)
        #expect(!ended)

        mic.start()
        try await wait { pcm.count > count }
        mic.stopHeartbeat()
        try await wait { ended }
        #expect(ended)
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(100)) }
    }
}
#endif
