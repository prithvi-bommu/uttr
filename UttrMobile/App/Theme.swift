import SwiftUI
import UIKit

/// The app's colors, each with a light and a dark version. Coral always means
/// the user's voice.
enum Theme {
    static let background = dynamic(0xF4F3F7, 0x121016)
    static let card = dynamic(0xFFFFFF, 0x221F2B)
    static let ink = dynamic(0x17131F, 0xF6F4FB)
    static let secondary = dynamic(0x5F596C, 0xB9B3C9)
    static let line = dynamic(0xDEDBE6, 0x393444)
    static let action = dynamic(0x5A45BD, 0xAE9EFF)
    static let onAction = dynamic(0xFFFFFF, 0x1B1235)
    static let link = dynamic(0x4A35AB, 0xB9ABFF)
    static let good = dynamic(0x1F8A3B, 0x2F9E4F)
    static let bad = dynamic(0xB3261E, 0xFF9A90)
    static let badFill = dynamic(0xB3261E, 0xC9382C)
    static let warning = Color(hex: 0xB45F06)
    static let voice = dynamic(0xE04A37, 0xFF7D6B)
    static let switchOff = dynamic(0xB9B5C4, 0x59555F)

    // The illustrations: a sky, three rows of sound-wave hills, and the things
    // standing in front of them.
    static let sky = dynamic(0xD9D0FF, 0x1F1740)
    static let hills = [dynamic(0xB7A8F5, 0x33256B), dynamic(0x7A65D6, 0x46339A), dynamic(0x4C38A0, 0x5A45BD)]
    static let figure = dynamic(0x4C38A0, 0xC9BEFF)
    static let onHills = Color(hex: 0xECE7FF)

    // Icon tiles in lists.
    static let indigoTile = Color(hex: 0x5A45BD)
    static let coralTile = Color(hex: 0xC2412F)
    static let grayTile = Color(hex: 0x5F596C)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        let light = UIColor(Color(hex: light)), dark = UIColor(Color(hex: dark))
        return Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The large button at the bottom of a screen.
struct MainButtonStyle: ButtonStyle {
    var fill = Theme.action
    var text = Theme.onAction

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(fill, in: .rect(cornerRadius: 16))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(Theme.link)
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// A white symbol on a colored tile, as in Settings.
struct IconTile: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color, in: .rect(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}
