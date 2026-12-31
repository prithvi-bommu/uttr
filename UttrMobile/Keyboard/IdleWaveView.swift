import SwiftUI

/// The red speaker and a quiet, still wave, shown before dictation starts.
struct IdleWaveView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, _ in
            let color = KeyboardColors.listening(colorScheme).color
            let width = WaveMorph.width - WaveMorph.mouthX
            let layer = WaveMorph.layers(progress: 0, level: 0, source: nil)[0]
            var path = Path()
            for step in 0...Int(width) {
                let point = CGPoint(
                    x: WaveMorph.mouthX + Double(step),
                    y: WaveMorph.height / 2
                        + WaveMorph.offset(layer: layer, x: Double(step), width: width, time: 0)
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.fill(SpeakerEmitter.path(in: SpeakerEmitter.rect, level: 0), with: .color(color))
            context.fill(SpeakerEmitter.eye(in: SpeakerEmitter.rect), with: .color(.black.opacity(0.75)))
        }
        .frame(width: WaveMorph.width, height: WaveMorph.height)
    }
}
