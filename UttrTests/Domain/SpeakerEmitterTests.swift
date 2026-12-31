import CoreGraphics
import Testing
@testable import Uttr

@Suite("SpeakerEmitter")
struct SpeakerEmitterTests {
    private let rect = SpeakerEmitter.rect

    @Test("the disc fits its frame and is vertically centred in the canvas")
    func fits() {
        let bounds = SpeakerEmitter.path(in: rect, level: 1).boundingRect
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(bounds))
        #expect(abs(rect.midY - WaveMorph.height / 2) < 1e-9)
        #expect(rect.width >= 13 && rect.width <= 14)
    }

    @Test("the mouth vertex is the disc's centre, where the wave starts")
    func mouthPoint() {
        let mouth = SpeakerEmitter.mouthPoint(in: rect)
        #expect(mouth == CGPoint(x: rect.midX, y: rect.midY))
        #expect(Double(mouth.x) == WaveMorph.mouthX)
    }

    @Test("the wedge is cut out on the right and solid on the left")
    func wedge() {
        let path = SpeakerEmitter.path(in: rect, level: 0)
        let mouth = SpeakerEmitter.mouthPoint(in: rect)
        #expect(!path.contains(CGPoint(x: mouth.x + rect.width * 0.4, y: mouth.y)))
        #expect(path.contains(CGPoint(x: mouth.x - rect.width * 0.3, y: mouth.y)))
    }

    @Test("the mouth half-angle widens with level and clamps")
    func openAngle() {
        #expect(SpeakerEmitter.openAngle(level: 0) == 0.18)
        #expect(abs(SpeakerEmitter.openAngle(level: 1) - 0.5) < 1e-9)
        #expect(SpeakerEmitter.openAngle(level: 9) == SpeakerEmitter.openAngle(level: 1))
        #expect(SpeakerEmitter.openAngle(level: -1) == 0.18)
        #expect(SpeakerEmitter.path(in: rect, level: 0) != SpeakerEmitter.path(in: rect, level: 1))
    }

    @Test("the eye sits above the centre and slightly right, inside the disc")
    func eye() {
        let eye = SpeakerEmitter.eye(in: rect).boundingRect
        #expect(eye.midY < rect.midY)
        #expect(eye.midX > rect.midX)
        #expect(abs(eye.width - 3) < 1e-9)
        #expect(SpeakerEmitter.path(in: rect, level: 0).boundingRect.contains(eye))
    }
}
