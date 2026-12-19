import Foundation
import Testing
@testable import Uttr

@Suite("IndicatorStyle")
struct IndicatorStyleTests {
    private let cloud = TranscriptionSource.cloud(provider: "OpenAI")

    private func symbol(_ name: String?, _ tint: IndicatorTint, _ effect: IndicatorEffect) -> IndicatorSymbol {
        IndicatorSymbol(name: name, tint: tint, effect: effect)
    }

    @Test("classic keeps today's behaviour")
    func classic() {
        #expect(IndicatorSymbols.transcribing(style: .classic, source: cloud)
            == symbol("cloud.fill", .blue, .pulse))
        #expect(IndicatorSymbols.transcribing(style: .classic, source: .onDevice) == .spinner)
        #expect(IndicatorSymbols.transcribing(style: .classic, source: nil) == .spinner)
        #expect(IndicatorSymbols.pasting(style: .classic) == .spinner)
    }

    @Test("waveform maps each source")
    func waveform() {
        #expect(IndicatorSymbols.transcribing(style: .waveform, source: cloud)
            == symbol("waveform", .blue, .variableColor))
        #expect(IndicatorSymbols.transcribing(style: .waveform, source: .onDevice)
            == symbol("laptopcomputer", .white, .breathe))
        #expect(IndicatorSymbols.transcribing(style: .waveform, source: nil)
            == symbol("waveform", .white, .none))
    }

    @Test("upload maps each source")
    func upload() {
        #expect(IndicatorSymbols.transcribing(style: .upload, source: cloud)
            == symbol("icloud.and.arrow.up.fill", .blue, .breathe))
        #expect(IndicatorSymbols.transcribing(style: .upload, source: .onDevice)
            == symbol("lock.laptopcomputer", .white, .pulse))
        #expect(IndicatorSymbols.transcribing(style: .upload, source: nil) == .spinner)
    }

    @Test("non-classic styles paste with a green bouncing checkmark")
    func pasting() {
        let check = symbol("checkmark.circle.fill", .green, .bounce)
        #expect(IndicatorSymbols.pasting(style: .waveform) == check)
        #expect(IndicatorSymbols.pasting(style: .upload) == check)
    }

    @Test("missing indicatorStyle key decodes to classic")
    func missingKey() throws {
        let decoded = try JSONDecoder().decode(UttrSettings.self, from: Data("{}".utf8))
        #expect(decoded.indicatorStyle == .classic)
    }

    @Test("indicatorStyle round-trips")
    func roundTrip() throws {
        for style in IndicatorStyle.allCases {
            var settings = UttrSettings()
            settings.indicatorStyle = style
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(UttrSettings.self, from: data).indicatorStyle == style)
        }
    }
}
