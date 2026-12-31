import SwiftUI

/// The red speaker and its wave while listening, splitting into three coloured
/// waves while transcribing. Before audio arrives it is a faint, still line.
struct KeyboardWaveView: View {
    /// The Mac pill's size is too small for the space the keys leave.
    static let scale = 1.6

    let phase: DictationController.Phase
    let level: Double
    let transcribingSince: Date

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin = Date()

    private var isTranscribing: Bool { phase == .transcribing }
    private var isMoving: Bool { phase == .listening || (isTranscribing && !reduceMotion) }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isMoving)) { timeline in
            let progress = progress(at: timeline.date)
            let time = isMoving ? timeline.date.timeIntervalSince(origin) : 0
            Canvas { context, _ in
                context.scaleBy(x: Self.scale, y: Self.scale)
                if phase == .listening || isTranscribing {
                    drawSpeaker(progress: progress, into: &context)
                    drawWaves(progress: progress, time: time, into: &context)
                } else {
                    drawIdleLine(into: &context)
                }
            }
        }
        .frame(width: WaveMorph.width * Self.scale, height: WaveMorph.height * Self.scale)
    }

    private func progress(at date: Date) -> Double {
        guard isTranscribing else { return 0 }
        return reduceMotion ? 1 : WaveMorph.progress(elapsed: date.timeIntervalSince(transcribingSince))
    }

    private func drawIdleLine(into context: inout GraphicsContext) {
        var path = Path()
        path.move(to: CGPoint(x: 8, y: WaveMorph.height / 2))
        path.addLine(to: CGPoint(x: WaveMorph.width - 8, y: WaveMorph.height / 2))
        context.stroke(path, with: .color(.secondary.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    private func drawSpeaker(progress: Double, into context: inout GraphicsContext) {
        let opacity = WaveMorph.labelOpacity(progress: progress)
        guard opacity > 0.001 else { return }
        let color = KeyboardColors.listening(colorScheme).color.opacity(opacity)
        context.fill(SpeakerEmitter.path(in: SpeakerEmitter.rect, level: level), with: .color(color))
        context.fill(SpeakerEmitter.eye(in: SpeakerEmitter.rect), with: .color(.black.opacity(0.75 * opacity)))
    }

    private func drawWaves(progress: Double, time: Double, into context: inout GraphicsContext) {
        // Adding light suits a dark panel but turns white on a light one.
        context.blendMode = colorScheme == .dark ? .plusLighter : .normal
        let red = KeyboardColors.listening(colorScheme)
        let target = KeyboardColors.transcribing(colorScheme)
        let range = WaveMorph.xRange(progress: progress)
        let width = range.upperBound - range.lowerBound
        let layers = WaveMorph.layers(progress: progress, level: level, palette: target)
        for (layer, end) in zip(layers, target) where layer.opacity > 0.001 {
            var path = Path()
            for step in 0...Int(width) {
                let point = CGPoint(
                    x: range.lowerBound + Double(step),
                    y: WaveMorph.height / 2 + WaveMorph.offset(layer: layer, x: Double(step), width: width, time: time)
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(
                path, with: .color(red.mixed(with: end, progress).color.opacity(layer.opacity)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}
