import Foundation

/// One drawn sine layer: everything the canvas needs, already interpolated.
struct WaveLayer: Equatable {
    /// Stroke colour; `alpha` carries the palette's own opacity.
    let color: WaveRGB
    /// Layer opacity on top of `color.alpha`.
    let opacity: Double
    /// Peak height in points.
    let amplitude: Double
    /// Sine cycles across the wave's width.
    let cycles: Double
    let phase: Double
    /// Animation speed, rad/s.
    let speed: Double
    /// 0 = envelope spreading out from the mouth, 1 = symmetric taper.
    let taper: Double
}

/// Pure geometry and colour maths for the listening → transcribing split.
/// Progress 0 is one red, level-driven line; progress 1 is three layered
/// colour waves; in between layers 1 and 2 peel off layer 0.
enum WaveMorph {
    static let height = 30.0
    static let width = 125.0
    /// Where the listening wave starts: the speaker's mouth.
    /// `Double` like the rest of the wave maths: a `CGFloat` range never equals a
    /// `Double` one inside `#expect` on Xcode 26.
    static let mouthX: Double = SpeakerEmitter.mouthPoint(in: SpeakerEmitter.rect).x
    static let duration = 0.6
    static let sourceFadeDuration = 0.3

    static let amplitudes = [0.95, 0.65, 0.8]
    static let listeningCycles = 3.1
    static let cycles = [2.8, 3.8, 2.1]
    static let phases = [0.0, 1.7, 3.1]
    static let opacities = [0.95, 0.7, 0.7]

    static func smoothstep(_ value: Double) -> Double {
        let clamped = min(1, max(0, value))
        return clamped * clamped * (3 - 2 * clamped)
    }

    /// Eased morph progress for `elapsed` seconds since the split began.
    static func progress(elapsed: Double) -> Double {
        smoothstep(elapsed / duration)
    }

    /// Horizontal extent of the wave: mouth to right edge, growing to full width.
    static func xRange(progress: Double) -> ClosedRange<Double> {
        (mouthX * (1 - progress))...width
    }

    /// Opacity of the emitter.
    static func labelOpacity(progress: Double) -> Double {
        1 - min(1, progress * 1.6)
    }

    static func layers(progress: Double, level: Double, source: TranscriptionSource?) -> [WaveLayer] {
        layers(progress: progress, level: level, palette: WavePalette.forSource(source))
    }

    static func layers(progress: Double, level: Double, palette: [WaveRGB]) -> [WaveLayer] {
        let unit = height / 2 - 2
        let listening = max(0.15, level) * unit
        return (0..<3).map { index in
            let target = amplitudes[index] * unit
            return WaveLayer(
                color: WavePalette.listening.mixed(with: palette[index], progress),
                opacity: index == 0 ? opacities[0] : opacities[index] * progress,
                amplitude: listening + (target - listening) * progress,
                cycles: listeningCycles + (cycles[index] - listeningCycles) * progress,
                phase: phases[index] * progress,
                speed: Double(5 + index),
                taper: progress
            )
        }
    }

    /// Wave envelope at `fraction` (0...1) along the wave. Listening: 0 at the
    /// mouth, full by 25 % of the length, back to 0 at the far end.
    /// Transcribing: symmetric sin(π·u). `taper` blends between them.
    static func envelope(fraction: Double, taper: Double) -> Double {
        let spread = fraction < 0.25
            ? sin(Double.pi / 2 * fraction / 0.25)
            : cos(Double.pi / 2 * (fraction - 0.25) / 0.75)
        return spread * (1 - taper) + sin(Double.pi * fraction) * taper
    }

    /// Vertical offset from the midline at `x` (0...width) of a wave `width` wide.
    static func offset(layer: WaveLayer, x: Double, width: Double, time: Double) -> Double {
        let envelope = envelope(fraction: x / width, taper: layer.taper)
        let angle = x / width * 2 * Double.pi * layer.cycles - time * layer.speed + layer.phase
        return sin(angle) * layer.amplitude * envelope
    }
}
