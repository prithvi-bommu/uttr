import SwiftUI

/// Sign in, connect another sign-in, sign out and delete the account.
struct AccountView: View {
    let model: AccountModel

    @State private var isConfirmingDeletion = false

    var body: some View {
        Form {
            if let account = model.state.account {
                signedIn(account)
            } else {
                signedOut
            }
            if let message = model.message {
                Section { Text(message) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Account")
        .disabled(model.isBusy)
        .overlay { if model.isBusy || model.state == .restoring { ProgressView().controlSize(.large) } }
        .onChange(of: model.message) {
            if let message = model.message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var signedOut: some View {
        Section {
            VStack(spacing: 12) {
                ForEach(SignInMethod.allCases, id: \.self) { method in
                    SignInButton(method: method, verb: "Sign in") { Task { await model.signIn(with: method) } }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text(
                "Optional: dictation works without an account. If you use Uttr on a Mac, sign in the same way "
                    + "here so both use one account and share Uttr Pro.")
                .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func signedIn(_ account: UttrAccount) -> some View {
        Section {
            LabeledContent("Email", value: account.email ?? "Hidden")
            LabeledContent(
                "Signs in with",
                value: SignInMethod.allCases.filter(account.connected.contains).map(\.displayName)
                    .joined(separator: " and "))
            Button("Sign out") { Task { await model.signOut() } }
        } footer: {
            Text("Signing out here leaves your other devices signed in.")
        }
        ForEach(model.unconnected, id: \.self) { method in
            Section {
                SignInButton(method: method, verb: "Connect") { Task { await model.connect(method) } }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Then either sign-in opens this account, on iPhone and Mac.").padding(.top, 8)
            }
        }
        Section {
            Button("Delete account", role: .destructive) { isConfirmingDeletion = true }
                .confirmationDialog(
                    "Delete your Uttr account?", isPresented: $isConfirmingDeletion, titleVisibility: .visible
                ) {
                    Button("Delete account", role: .destructive) { Task { await model.deleteAccount() } }
                } message: {
                    Text(
                        "Your account, email address and connected sign-ins are deleted, on every device. This "
                            + "can\u{2019}t be undone. If you cancelled Uttr Pro, any time left on it is lost.")
                }
        } footer: {
            Text(
                "Your API keys and settings stay on this iPhone. If you bought Uttr Pro, RevenueCat and Apple or "
                    + "Stripe keep records of the purchase.")
        }
    }
}

/// Drawn to Apple's and Google's button guidelines. Both open the browser sheet,
/// so Apple's own button, which starts a different flow, is not used.
struct SignInButton: View {
    let method: SignInMethod
    let verb: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .headline) private var logoSize = 20

    var body: some View {
        let isDark = colorScheme == .dark
        let isApple = method == .apple
        let fill: Color = isApple ? (isDark ? .white : .black) : Color(hex: isDark ? 0x131314 : 0xFFFFFF)
        let text: Color = isApple ? (isDark ? .black : .white) : Color(hex: isDark ? 0xE3E3E3 : 0x1F1F1F)
        let border: Color = isApple ? .clear : Color(hex: isDark ? 0x8E918F : 0x747775)
        Button(action: action) {
            HStack(spacing: 10) {
                (isApple ? Image(systemName: "apple.logo") : Image("GoogleG"))
                    .resizable()
                    .scaledToFit()
                    .frame(width: logoSize, height: logoSize)
                    .accessibilityHidden(true)
                Text(verb == "Connect" ? "Connect \(method.displayName)" : "\(verb) with \(method.displayName)")
                    .font(.headline)
            }
            .foregroundStyle(text)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54)
            // A form clips its rows to rounder corners than our other buttons have.
            .background(fill, in: .capsule)
            .overlay { Capsule().strokeBorder(border) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
