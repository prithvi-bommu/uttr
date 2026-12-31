import CoreGraphics
import SwiftUI

/// The listening emitter: a red disc with a wedge-shaped mouth on its right
/// that opens as the mic level rises, and one small eye. Pure geometry so the
/// wave can start exactly at the mouth and tests can check the shape.
enum SpeakerEmitter {
    static let diameter = 14.0
    /// Frame inside the wave canvas, vertically centred, at the left edge.
    static let rect = CGRect(
        x: 1,
        y: (WaveMorph.height - diameter) / 2,
        width: diameter,
        height: diameter
    )

    static let eyeRadius = 1.5

    /// Mouth half-angle in radians: wider as the level rises.
    static func openAngle(level: Double) -> Double {
        0.18 + 0.32 * min(1, max(0, level))
    }

    /// The mouth vertex, where the wave starts: the disc's centre.
    static func mouthPoint(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    /// Disc with the mouth wedge cut out: an arc from +open to 2π−open around
    /// the centre, closed through the centre.
    static func path(in rect: CGRect, level: Double) -> Path {
        let center = mouthPoint(in: rect)
        let radius = rect.width / 2
        let open = openAngle(level: level)
        let steps = 48
        var path = Path()
        path.move(to: center)
        for step in 0...steps {
            let angle = open + (2 * Double.pi - 2 * open) * Double(step) / Double(steps)
            path.addLine(to: CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle)))
        }
        path.closeSubpath()
        return path
    }

    /// The eye: above the centre and slightly right.
    static func eye(in rect: CGRect) -> Path {
        let center = mouthPoint(in: rect)
        let eyeCenter = CGPoint(x: center.x + 0.5, y: center.y - 0.55 * rect.width / 2)
        return Path(ellipseIn: CGRect(
            x: eyeCenter.x - eyeRadius,
            y: eyeCenter.y - eyeRadius,
            width: eyeRadius * 2,
            height: eyeRadius * 2
        ))
    }
}
