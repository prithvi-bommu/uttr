import CoreGraphics
import SwiftUI

/// Side-profile head silhouette facing right, with an open mouth whose gap
/// widens with the mic level. Pure geometry so the wave can start exactly at
/// the mouth and tests can check the shape.
enum SpeakerHead {
    /// Head frame inside the wave canvas, placed so the mouth sits on the
    /// canvas midline (where the wave's baseline is).
    static let rect = CGRect(
        x: 0,
        y: WaveMorph.height / 2 - mouthFractionY * 22,
        width: 20,
        height: 22
    )

    /// Mouth position as a fraction of the head rect.
    static let mouthFractionX = 0.90
    static let mouthFractionY = 0.58

    /// The mouth opening on the lips, in the rect's coordinates.
    static func mouth(in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + rect.width * mouthFractionX,
            y: rect.minY + rect.height * mouthFractionY
        )
    }

    /// Silhouette: back of head, forehead, nose, an open mouth notch, chin
    /// and a short neck. `level` (0...1) opens the mouth wider.
    static func path(in rect: CGRect, level: Double) -> Path {
        let open = 0.04 + 0.08 * min(1, max(0, level))
        let upper = mouthFractionY - open / 2
        let lower = mouthFractionY + open / 2
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.20, 1.0))
        path.addLine(to: point(0.20, 0.80))
        path.addCurve(to: point(0.03, 0.52), control1: point(0.10, 0.74), control2: point(0.03, 0.66))
        path.addCurve(to: point(0.50, 0.0), control1: point(0.0, 0.26), control2: point(0.22, 0.0))
        path.addCurve(to: point(0.88, 0.30), control1: point(0.72, 0.0), control2: point(0.87, 0.14))
        path.addLine(to: point(0.90, 0.38))
        path.addLine(to: point(1.0, 0.46))
        path.addLine(to: point(0.92, 0.50))
        path.addLine(to: point(mouthFractionX, upper))
        path.addLine(to: point(0.80, upper))
        path.addLine(to: point(0.80, lower))
        path.addLine(to: point(0.89, lower))
        path.addQuadCurve(to: point(0.78, 0.84), control: point(0.88, 0.80 + open / 2))
        path.addLine(to: point(0.62, 0.88))
        path.addLine(to: point(0.62, 1.0))
        path.closeSubpath()
        return path
    }
}
