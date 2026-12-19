import SwiftUI

/// The pill's wave graphic for listening, transcribing and pasting, drawn in
/// one Canvas so the listening → transcribing split needs no layout change.
/// Progress comes from the model's stored split start time against the
/// timeline date; the frame is fixed. With Reduce Motion the waves are still.
struct DictationWaveView: View {
    let model: RecordingIndicatorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin = Date()

    private var isListening: Bool { model.phase == .recording }
    private var stillFrame: Bool { reduceMotion && !isListening }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: stillFrame)) { timeline in
            let date = timeline.date
            let progress = self.progress(at: date)
            let layers = WaveMorph.layers(progress: progress, level: Double(model.level), palette: palette(at: date))
            let time = stillFrame ? 0 : date.timeIntervalSince(origin)
            ZStack {
                Canvas { context, _ in
                    Self.drawEmitter(level: Double(model.level), progress: progress, into: &context)
                    Self.draw(layers, progress: progress, time: time, into: &context)
                }
            }
        }
        .frame(width: WaveMorph.width, height: WaveMorph.height)
    }

    private func progress(at date: Date) -> Double {
        if isListening { return 0 }
        guard !reduceMotion, let start = model.morphStart else { return 1 }
        return WaveMorph.progress(elapsed: date.timeIntervalSince(start))
    }

    /// Palette for the engine now showing, fading from the previous one when
    /// the engine reports late or the pill falls back to on-device.
    private func palette(at date: Date) -> [WaveRGB] {
        let target = WavePalette.forSource(model.displaySource)
        guard !reduceMotion, let start = model.sourceFadeStart else { return target }
        let amount = WaveMorph.smoothstep(date.timeIntervalSince(start) / WaveMorph.sourceFadeDuration)
        return WavePalette.blend(WavePalette.forSource(model.sourceFadeFrom), target, amount)
    }

    private static func drawEmitter(level: Double, progress: Double, into context: inout GraphicsContext) {
        let opacity = WaveMorph.labelOpacity(progress: progress)
        guard opacity > 0.001 else { return }
        context.fill(
            SpeakerEmitter.path(in: SpeakerEmitter.rect, level: level),
            with: .color(WavePalette.listening.color.opacity(opacity))
        )
        context.fill(SpeakerEmitter.eye(in: SpeakerEmitter.rect), with: .color(.black.opacity(0.75 * opacity)))
    }

    private static func draw(
        _ layers: [WaveLayer], progress: Double, time: Double, into context: inout GraphicsContext
    ) {
        context.blendMode = .plusLighter
        let range = WaveMorph.xRange(progress: progress)
        let width = range.upperBound - range.lowerBound
        for layer in layers where layer.opacity > 0.001 {
            var path = Path()
            for step in 0...Int(width) {
                let local = Double(step)
                let point = CGPoint(
                    x: range.lowerBound + local,
                    y: WaveMorph.height / 2 + WaveMorph.offset(layer: layer, x: local, width: width, time: time)
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(
                path,
                with: .color(layer.color.color.opacity(layer.opacity)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
