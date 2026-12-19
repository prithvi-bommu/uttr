import SwiftUI

/// Draws an `IndicatorSymbol`: the spinner, or one `Image` whose symbol
/// morphs via `.replace` when the mapping changes (e.g. cloud → on-device).
struct IndicatorSymbolView: View {
    let symbol: IndicatorSymbol
    @State private var bounceTrigger = 0

    var body: some View {
        if let name = symbol.name {
            Image(systemName: name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Self.color(symbol.tint))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: symbol.effect == .pulse)
                .symbolEffect(.breathe, options: .repeating, isActive: symbol.effect == .breathe)
                .symbolEffect(
                    .variableColor.iterative.reversing,
                    options: .repeating,
                    isActive: symbol.effect == .variableColor
                )
                .symbolEffect(.bounce, options: .nonRepeating, value: bounceTrigger)
                .onAppear { if symbol.effect == .bounce { bounceTrigger += 1 } }
        } else {
            ProgressView()
                .controlSize(.small)
                .tint(.white)
        }
    }

    static func color(_ tint: IndicatorTint) -> Color {
        switch tint {
        case .blue: Color(red: 0.45, green: 0.75, blue: 1.0)
        case .white: .white
        case .green: Color(red: 0.4, green: 0.85, blue: 0.5)
        }
    }
}
