import Foundation
import Testing
@testable import Uttr

@Suite("WaveMorph")
struct WaveMorphTests {
    private let cloud = TranscriptionSource.cloud(provider: "OpenAI")
    private let unit = WaveMorph.height / 2 - 2

    @Test("progress 0 is one red level-driven line; the other layers are invisible")
    func listening() {
        let layers = WaveMorph.layers(progress: 0, level: 0.5, source: cloud)
        #expect(layers.count == 3)
        #expect(layers[0].color == WaveRGB(red: 255, green: 69, blue: 58))
        #expect(layers[0].opacity == 0.95)
        #expect(layers[1].opacity == 0 && layers[2].opacity == 0)
        #expect(layers.allSatisfy { abs($0.amplitude - 0.5 * unit) < 1e-9 })
        #expect(layers.allSatisfy { $0.cycles == 3.1 && $0.phase == 0 && $0.taper == 0 })
    }

    @Test("silence keeps a small moving line")
    func silence() {
        let layers = WaveMorph.layers(progress: 0, level: 0, source: nil)
        #expect(abs(layers[0].amplitude - 0.15 * unit) < 1e-9)
        #expect(layers[0].speed == 5)
    }

    @Test("progress 1 is the full palette and fixed amplitudes, whatever the level")
    func transcribing() {
        let layers = WaveMorph.layers(progress: 1, level: 0.9, source: .onDevice)
        #expect(layers.map(\.color) == WavePalette.onDevice)
        #expect(layers.map(\.opacity) == [0.95, 0.7, 0.7])
        #expect(layers.map(\.cycles) == [2.8, 3.8, 2.1])
        #expect(layers.allSatisfy { $0.taper == 1 })
        #expect(layers.map(\.phase) == [0, 1.7, 3.1])
        #expect(layers.map(\.speed) == [5, 6, 7])
        for (layer, factor) in zip(layers, [0.95, 0.65, 0.8]) {
            #expect(abs(layer.amplitude - factor * unit) < 1e-9)
        }
    }

    @Test("a midpoint blends colour, shape and opacity")
    func midpoint() {
        let layers = WaveMorph.layers(progress: 0.5, level: 0, source: .cloud(provider: "x"))
        #expect(abs(layers[1].opacity - 0.35) < 1e-9)
        #expect(abs(layers[1].cycles - 3.45) < 1e-9)
        #expect(abs(layers[1].phase - 0.85) < 1e-9)
        #expect(layers[0].color == WavePalette.listening.mixed(with: WavePalette.cloud[0], 0.5))
    }

    @Test("progress is smoothstep over 0.6 s and clamps")
    func easing() {
        #expect(WaveMorph.progress(elapsed: -1) == 0)
        #expect(abs(WaveMorph.progress(elapsed: 0.3) - 0.5) < 1e-9)
        #expect(WaveMorph.progress(elapsed: 5) == 1)
    }

    @Test("listening envelope is 0 at the mouth, full at 25 %, 0 at the far end")
    func envelope() {
        #expect(WaveMorph.envelope(fraction: 0, taper: 0) == 0)
        #expect(abs(WaveMorph.envelope(fraction: 0.25, taper: 0) - 1) < 1e-9)
        #expect(abs(WaveMorph.envelope(fraction: 1, taper: 0)) < 1e-9)
        #expect(WaveMorph.envelope(fraction: 0.1, taper: 0) < WaveMorph.envelope(fraction: 0.2, taper: 0))
        // Fully split: the symmetric sin(π·u) taper.
        #expect(abs(WaveMorph.envelope(fraction: 0.5, taper: 1) - 1) < 1e-9)
        #expect(abs(WaveMorph.envelope(fraction: 0.1, taper: 1) - WaveMorph.envelope(fraction: 0.9, taper: 1)) < 1e-9)
    }

    @Test("the listening wave starts at the mouth with no offset")
    func startsAtMouth() {
        let layer = WaveMorph.layers(progress: 0, level: 1, source: nil)[0]
        #expect(abs(WaveMorph.offset(layer: layer, x: 0, width: 160, time: 3)) < 1e-9)
    }

    @Test("wave extent grows from the mouth to full width")
    func extent() {
        #expect(WaveMorph.xRange(progress: 0) == WaveMorph.mouthX...125)
        #expect(WaveMorph.xRange(progress: 1) == 0...125)
        #expect(abs(WaveMorph.xRange(progress: 0.5).lowerBound - WaveMorph.mouthX / 2) < 1e-9)
    }

    @Test("dot and text are gone by progress 1/1.6")
    func labelFade() {
        #expect(WaveMorph.labelOpacity(progress: 0) == 1)
        #expect(abs(WaveMorph.labelOpacity(progress: 0.625)) < 1e-9)
        #expect(WaveMorph.labelOpacity(progress: 1) == 0)
    }

    @Test("wave tapers to the midline at both ends and stays inside the frame")
    func geometry() {
        for layer in WaveMorph.layers(progress: 1, level: 1, source: nil) {
            #expect(abs(WaveMorph.offset(layer: layer, x: 0, width: WaveMorph.width, time: 1)) < 1e-9)
            #expect(abs(WaveMorph.offset(layer: layer, x: WaveMorph.width, width: WaveMorph.width, time: 1)) < 1e-9)
            for x in stride(from: 0.0, through: WaveMorph.width, by: 1) {
                #expect(abs(WaveMorph.offset(layer: layer, x: x, width: WaveMorph.width, time: 2)) <= unit + 1e-9)
            }
        }
    }

    @MainActor
    @Test("model: only listening → transcribing animates, and engine changes fade")
    func model() {
        let model = RecordingIndicatorModel()
        let now = Date()
        model.enter(.recording, now: now)
        model.enter(.transcribing, now: now)
        #expect(model.morphStart == now)
        model.enter(.transcribing, now: now.addingTimeInterval(1))
        #expect(model.morphStart == now)

        model.applySource(.cloud(provider: "OpenAI"), now: now)
        #expect(model.sourceFadeFrom == nil && model.sourceFadeStart == now)
        model.applySource(nil, now: now.addingTimeInterval(2)) // engine finished
        #expect(model.displaySource == .cloud(provider: "OpenAI"))
        #expect(model.sourceFadeStart == now)

        model.resetSource()
        model.enter(.transcribing, now: now) // Preview-style direct entry from idle state
        model.enter(.pasting)
        model.enter(.transcribing)
        #expect(model.morphStart == nil)
    }
}
