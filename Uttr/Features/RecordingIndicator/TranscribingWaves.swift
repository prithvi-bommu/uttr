import SwiftUI

/// An RGB colour in 0...255 channels, kept as a plain value so the palette
/// mapping is testable without SwiftUI.
struct WaveRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    var alpha: Double = 1

    var color: Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha)
    }
}

/// Wave colours per engine, so the pill shows at a glance where audio goes:
/// cool blues for cloud, warm ember tones for on-device, white until the
/// engine has reported.
enum WavePalette {
    static let cloud = [
        WaveRGB(red: 90, green: 170, blue: 255),
        WaveRGB(red: 150, green: 110, blue: 255),
        WaveRGB(red: 60, green: 215, blue: 200)
    ]
    static let onDevice = [
        WaveRGB(red: 255, green: 150, blue: 70),
        WaveRGB(red: 255, green: 90, blue: 120),
        WaveRGB(red: 255, green: 205, blue: 90)
    ]
    static let unknown = Array(repeating: WaveRGB(red: 255, green: 255, blue: 255, alpha: 0.5), count: 3)

    static func forSource(_ source: TranscriptionSource?) -> [WaveRGB] {
        switch source {
        case .cloud: cloud
        case .onDevice: onDevice
        case nil: unknown
        }
    }
}

/// Three layered sine waves, drawn on a Canvas and animated by a
/// TimelineView. Replaces the spinner/label while transcribing and pasting.
/// With Reduce Motion it draws a single still frame.
struct TranscribingWaves: View {
    static let size = CGSize(width: 110, height: 28)
    static let amplitudes: [Double] = [0.95, 0.65, 0.8]
    static let cycles: [Double] = [2, 3, 1.4]
    static let phases: [Double] = [0, 1.7, 3.1]

    let source: TranscriptionSource?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                Self.draw(into: &context, size: size, time: time, palette: WavePalette.forSource(source))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// Vertical offset from the midline for layer `layer` at `x` (0...width).
    static func offset(layer: Int, x: Double, width: Double, height: Double, time: Double) -> Double {
        let amplitude = amplitudes[layer] * (height / 2 - 2.5)
        let envelope = sin(Double.pi * x / width)
        let angle = x / width * 2 * Double.pi * cycles[layer] - time * Double(4 + layer) + phases[layer]
        return sin(angle) * amplitude * envelope
    }

    private static func draw(into context: inout GraphicsContext, size: CGSize, time: Double, palette: [WaveRGB]) {
        context.blendMode = .plusLighter
        let mid = size.height / 2
        for layer in 0..<amplitudes.count {
            var path = Path()
            for step in 0...Int(size.width) {
                let x = Double(step)
                let point = CGPoint(
                    x: x,
                    y: mid + offset(layer: layer, x: x, width: size.width, height: size.height, time: time)
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let opacity = layer == 0 ? 0.95 : 0.7
            context.stroke(
                path,
                with: .color(palette[layer].color.opacity(opacity)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
