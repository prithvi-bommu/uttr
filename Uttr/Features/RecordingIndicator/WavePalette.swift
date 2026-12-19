import SwiftUI

/// An RGB colour in 0...255 channels, kept as a plain value so the palette
/// and morph maths are testable without SwiftUI.
struct WaveRGB: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    var alpha: Double = 1

    var color: Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha)
    }

    /// Linear blend towards `other`; `amount` 0 is self, 1 is `other`.
    func mixed(with other: WaveRGB, _ amount: Double) -> WaveRGB {
        WaveRGB(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount,
            alpha: alpha + (other.alpha - alpha) * amount
        )
    }
}

/// Wave colours per engine, so the pill shows at a glance where audio goes:
/// cool blues for cloud, warm ember tones for on-device, white until the
/// engine has reported.
enum WavePalette {
    static let listening = WaveRGB(red: 255, green: 69, blue: 58)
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

    static func blend(_ from: [WaveRGB], _ to: [WaveRGB], _ amount: Double) -> [WaveRGB] {
        zip(from, to).map { $0.mixed(with: $1, amount) }
    }
}
