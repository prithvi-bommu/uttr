import CoreGraphics
import Testing
@testable import Uttr

@Suite("SpeakerHead")
struct SpeakerHeadTests {
    private let rect = SpeakerHead.rect

    @Test("the mouth sits inside the head's bounds, on its right side")
    func mouthPosition() {
        let mouth = SpeakerHead.mouth(in: rect)
        let bounds = SpeakerHead.path(in: rect, level: 0).boundingRect
        #expect(bounds.contains(mouth))
        #expect(mouth.x > rect.midX)
    }

    @Test("the head fits inside its frame and the wave canvas")
    func fits() {
        let bounds = SpeakerHead.path(in: rect, level: 1).boundingRect
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(bounds))
        #expect(bounds.minY >= 0 && bounds.maxY <= WaveMorph.height)
    }

    @Test("the mouth is on the canvas midline, where the wave starts")
    func mouthOnMidline() {
        let mouth = SpeakerHead.mouth(in: rect)
        #expect(abs(mouth.y - WaveMorph.height / 2) < 1e-9)
        #expect(mouth.x == WaveMorph.mouthX)
    }

    @Test("a louder level opens the mouth wider")
    func mouthOpens() {
        #expect(SpeakerHead.path(in: rect, level: 0) != SpeakerHead.path(in: rect, level: 1))
    }
}
