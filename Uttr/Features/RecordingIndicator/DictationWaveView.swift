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
                    Self.draw(layers, progress: progress, time: time, into: &context)
                }
                listeningLabels(date: date, progress: progress)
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

    private func listeningLabels(date: Date, progress: Double) -> some View {
        let beat = 0.5 - 0.5 * cos(2 * Double.pi * date.timeIntervalSince(origin) / 1.4)
        return HStack(spacing: 0) {
            Circle()
                .fill(.red)
                .frame(width: 8, height: 8)
                .opacity(1 - 0.65 * beat)
            Spacer(minLength: 0)
            Text("Listening")
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
        .opacity(WaveMorph.labelOpacity(progress: progress))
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
