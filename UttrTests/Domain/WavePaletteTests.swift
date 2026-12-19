import Foundation
import Testing
@testable import Uttr

@Suite("WavePalette")
struct WavePaletteTests {
    private func rgb(_ palette: [WaveRGB]) -> [[Double]] {
        palette.map { [$0.red, $0.green, $0.blue] }
    }

    @Test("cloud uses the blue / violet / teal layers")
    func cloud() {
        let palette = WavePalette.forSource(.cloud(provider: "OpenAI"))
        #expect(rgb(palette) == [[90, 170, 255], [150, 110, 255], [60, 215, 200]])
    }

    @Test("on device uses the orange / pink / amber layers")
    func onDevice() {
        #expect(rgb(WavePalette.forSource(.onDevice)) == [[255, 150, 70], [255, 90, 120], [255, 205, 90]])
    }

    @Test("unknown source is three half-opaque white layers")
    func unknown() {
        let palette = WavePalette.forSource(nil)
        #expect(palette.count == 3)
        #expect(palette.allSatisfy { $0.red == 255 && $0.green == 255 && $0.blue == 255 && $0.alpha == 0.5 })
    }

    @Test("blend moves linearly between palettes")
    func blend() {
        let mid = WavePalette.blend(WavePalette.cloud, WavePalette.onDevice, 0.5)
        #expect(mid[0].red == 172.5)
        #expect(WavePalette.blend(WavePalette.cloud, WavePalette.onDevice, 0) == WavePalette.cloud)
        #expect(WavePalette.blend(WavePalette.cloud, WavePalette.onDevice, 1) == WavePalette.onDevice)
    }

    @Test("a config.json still carrying the removed indicatorStyle key decodes")
    func legacyIndicatorStyleKey() throws {
        let json = Data(#"{"hasCompletedOnboarding": true, "indicatorStyle": "waveform"}"#.utf8)
        let decoded = try JSONDecoder().decode(UttrSettings.self, from: json)
        #expect(decoded.hasCompletedOnboarding == true)
    }
}
