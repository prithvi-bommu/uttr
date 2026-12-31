import SwiftUI
import UIKit

/// The keyboard draws straight on iOS's own panel, light or dark. The waves
/// use deeper shades on the light panel, where the Mac's bright ones wash out.
enum KeyboardColors {
    static let key = dynamic(light: UIColor.white, dark: UIColor(white: 1, alpha: 0.3))
    static let function = dynamic(light: UIColor(red: 0.75, green: 0.75, blue: 0.78, alpha: 1),
                                  dark: UIColor(white: 1, alpha: 0.14))

    static func listening(_ scheme: ColorScheme) -> WaveRGB {
        scheme == .dark ? WavePalette.listening : WaveRGB(red: 211, green: 38, blue: 27)
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}
