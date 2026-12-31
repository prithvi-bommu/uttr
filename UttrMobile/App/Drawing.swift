import SwiftUI

/// Redraws its content about 30 times a second. It stands still, at a moment
/// that makes a good picture, with Reduce Motion on or the app not in front.
struct Moving<Content: View>: View {
    var restingTime = 0.0
    @ViewBuilder let content: (Double) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var began = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase != .active)) { timeline in
            content(reduceMotion ? restingTime : timeline.date.timeIntervalSince(began))
        }
    }
}

/// A row of hills: how far its crest line is from the bottom, and its height.
struct Hill {
    let fromBottom: Double
    let swell: Double
}

/// Uttr's landscape: rows of slow sound waves.
struct Hills: View {
    let rows: [Hill]

    private static let speeds = [15.0, -22, 32]
    private static let wavelength = 195.0

    var body: some View {
        Moving { time in
            Canvas { context, size in
                for (index, row) in rows.enumerated() {
                    let shift = time * Self.speeds[index]
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    for x in stride(from: 0, through: size.width + 6, by: 6) {
                        let angle = (x + shift) / Self.wavelength * 2 * Double.pi + Double(index)
                        path.addLine(to: CGPoint(x: x, y: size.height - row.fromBottom - sin(angle) * row.swell / 2))
                    }
                    path.addLine(to: CGPoint(x: size.width + 6, y: size.height))
                    context.fill(path, with: .color(Theme.hills[index]))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension GraphicsContext {
    func line(_ path: Path, _ color: Color, width: Double) {
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func line(from start: CGPoint, to end: CGPoint, _ color: Color, width: Double) {
        line(Path { $0.move(to: start); $0.addLine(to: end) }, color, width: width)
    }

    /// The microphone from the icon's letter t. The head is 90 wide and starts
    /// at the origin's height; the stem is 350 tall in all.
    func microphone(_ color: Color, grille: Color) {
        line(
            Path {
                $0.move(to: CGPoint(x: 0, y: 168))
                $0.addLine(to: CGPoint(x: 0, y: 300))
                $0.addQuadCurve(to: CGPoint(x: 40, y: 350), control: CGPoint(x: 0, y: 350))
            }, color, width: 42)
        fill(Path(roundedRect: CGRect(x: -45, y: 8, width: 90, height: 146), cornerRadius: 45), with: .color(color))
        for y in [62.0, 98] {
            line(from: CGPoint(x: -20, y: y), to: CGPoint(x: 20, y: y), grille, width: 13)
        }
        line(from: CGPoint(x: -54, y: 168), to: CGPoint(x: 54, y: 168), color, width: 36)
    }

    /// Sound leaving both sides of `center`, brightening outward.
    func sound(around center: CGPoint, gap: Double, reach: [Double], width: Double, time: Double) {
        for (index, distance) in reach.enumerated() {
            let strength = 0.62 - 0.38 * cos(time * 3.5 - Double(index) * 0.8)
            for side in [-1.0, 1] {
                let end = center.x + side * (gap + distance * 0.72)
                let path = Path {
                    $0.move(to: CGPoint(x: end, y: center.y - distance * 0.6))
                    $0.addQuadCurve(
                        to: CGPoint(x: end, y: center.y + distance * 0.6),
                        control: CGPoint(x: center.x + side * (gap + distance * 1.12), y: center.y))
                }
                line(path, Theme.voice.opacity(strength), width: width)
            }
        }
    }
}

/// The word "uttr" with its two microphones, the same shapes as the app icon
/// (`Scripts/render-ios-icon.swift`).
struct UttrLogo: View {
    var color = Theme.figure
    var grille = Theme.sky

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 850
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -90, y: 14)
            context.line(
                Path {
                    $0.move(to: CGPoint(x: 130, y: 210))
                    $0.addLine(to: CGPoint(x: 130, y: 355))
                    $0.addQuadCurve(to: CGPoint(x: 215, y: 445), control: CGPoint(x: 130, y: 445))
                    $0.addQuadCurve(to: CGPoint(x: 300, y: 355), control: CGPoint(x: 300, y: 445))
                    $0.addLine(to: CGPoint(x: 300, y: 210))
                }, color, width: 60)
            for x in [432.0, 618] { drawT(x, in: context) }
            context.line(
                Path {
                    $0.move(to: CGPoint(x: 790, y: 210))
                    $0.addLine(to: CGPoint(x: 790, y: 445))
                    $0.move(to: CGPoint(x: 790, y: 330))
                    $0.addQuadCurve(to: CGPoint(x: 895, y: 214), control: CGPoint(x: 795, y: 205))
                }, color, width: 60)
        }
        .aspectRatio(850 / 500, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Uttr")
    }

    private func drawT(_ x: Double, in context: GraphicsContext) {
        context.line(
            Path {
                $0.move(to: CGPoint(x: x, y: 212))
                $0.addLine(to: CGPoint(x: x, y: 370))
                $0.addQuadCurve(to: CGPoint(x: x + 58, y: 445), control: CGPoint(x: x, y: 445))
            }, color, width: 60)
        context.fill(
            Path(roundedRect: CGRect(x: x - 58, y: -4, width: 116, height: 196), cornerRadius: 58), with: .color(color))
        for y in [68.0, 116] {
            context.line(from: CGPoint(x: x - 27, y: y), to: CGPoint(x: x + 27, y: y), grille, width: 18)
        }
        context.line(from: CGPoint(x: x - 68, y: 212), to: CGPoint(x: x + 68, y: 212), color, width: 48)
    }
}
