import SwiftUI

/// "Sign in with Apple" and "Sign in with Google", drawn to each company's
/// button guidelines. Apple's own button is not used: it starts the native
/// flow, which Developer ID apps cannot use.
struct SignInButtons: View {
    let state: AccountState
    let onSignIn: (SignInMethod) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var inProgress: Bool {
        if case .signingIn = state { true } else { false }
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(SignInMethod.allCases, id: \.self) { method in
                button(method)
            }
            if inProgress {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(inProgress || state == .restoring)
    }

    private func button(_ method: SignInMethod) -> some View {
        let style = Style(method: method, dark: colorScheme == .dark)
        return Button {
            onSignIn(method)
        } label: {
            HStack(spacing: 8) {
                logo(method)
                    .frame(width: 16, height: 16)
                Text("Sign in with \(method.displayName)")
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(style.text)
            .frame(width: 240, height: 34)
            .background(style.fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(style.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func logo(_ method: SignInMethod) -> some View {
        switch method {
        case .apple:
            Image(systemName: "apple.logo")
                .resizable()
                .scaledToFit()
        case .google:
            Image("GoogleG")
                .resizable()
                .scaledToFit()
        }
    }

    private struct Style {
        let fill: Color
        let text: Color
        let border: Color

        init(method: SignInMethod, dark: Bool) {
            switch method {
            case .apple:
                fill = dark ? .white : .black
                text = dark ? .black : .white
                border = .clear
            case .google:
                fill = Color(hex: dark ? 0x131314 : 0xFFFFFF)
                text = Color(hex: dark ? 0xE3E3E3 : 0x1F1F1F)
                border = Color(hex: dark ? 0x8E918F : 0x747775)
            }
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
