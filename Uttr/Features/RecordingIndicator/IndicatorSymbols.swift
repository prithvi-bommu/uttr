import Foundation

/// Colour of an indicator symbol. Kept independent of SwiftUI so the mapping
/// stays a pure, testable value.
enum IndicatorTint: Equatable, Sendable {
    case blue, white, green
}

/// Animation applied to an indicator symbol.
enum IndicatorEffect: Equatable, Sendable {
    case none
    /// Repeating `.pulse`.
    case pulse
    /// Repeating `.breathe`.
    case breathe
    /// Repeating `.variableColor.iterative.reversing`.
    case variableColor
    /// One `.bounce` when the symbol appears.
    case bounce
}

/// What the pill draws in place of the spinner. `name == nil` means the
/// spinner (`ProgressView`).
struct IndicatorSymbol: Equatable, Sendable {
    let name: String?
    let tint: IndicatorTint
    let effect: IndicatorEffect

    static let spinner = IndicatorSymbol(name: nil, tint: .white, effect: .none)
}

/// Pure mapping from `(style, source)` to the symbol the pill shows.
enum IndicatorSymbols {
    static func transcribing(style: IndicatorStyle, source: TranscriptionSource?) -> IndicatorSymbol {
        switch style {
        case .classic: classic(source)
        case .waveform: waveform(source)
        case .upload: upload(source)
        }
    }

    static func pasting(style: IndicatorStyle) -> IndicatorSymbol {
        switch style {
        case .classic: .spinner
        case .waveform, .upload: IndicatorSymbol(name: "checkmark.circle.fill", tint: .green, effect: .bounce)
        }
    }

    private static func classic(_ source: TranscriptionSource?) -> IndicatorSymbol {
        switch source {
        case .cloud: IndicatorSymbol(name: "cloud.fill", tint: .blue, effect: .pulse)
        case .onDevice, nil: .spinner
        }
    }

    private static func waveform(_ source: TranscriptionSource?) -> IndicatorSymbol {
        switch source {
        case .cloud: IndicatorSymbol(name: "waveform", tint: .blue, effect: .variableColor)
        case .onDevice: IndicatorSymbol(name: "laptopcomputer", tint: .white, effect: .breathe)
        case nil: IndicatorSymbol(name: "waveform", tint: .white, effect: .none)
        }
    }

    private static func upload(_ source: TranscriptionSource?) -> IndicatorSymbol {
        switch source {
        case .cloud: IndicatorSymbol(name: "icloud.and.arrow.up.fill", tint: .blue, effect: .breathe)
        case .onDevice: IndicatorSymbol(name: "lock.laptopcomputer", tint: .white, effect: .pulse)
        case nil: .spinner
        }
    }
}
