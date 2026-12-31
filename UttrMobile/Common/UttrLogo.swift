import SwiftUI

/// The word "uttr" with its two microphones, the same shapes as the app icon
/// (`Scripts/render-ios-icon.swift`).
struct UttrLogo: View {
    let color: Color
    /// The lines across the microphones, in the color behind the logo.
    let grille: Color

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

extension GraphicsContext {
    func line(_ path: Path, _ color: Color, width: Double) {
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func line(from start: CGPoint, to end: CGPoint, _ color: Color, width: Double) {
        line(Path { $0.move(to: start); $0.addLine(to: end) }, color, width: width)
    }
}
