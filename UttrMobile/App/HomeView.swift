import SwiftUI

/// Whether Uttr is ready, what to fix if not, and how to use it.
struct HomeView: View {
    let model: SetupModel
    let accounts: AccountModel
    let pro: ProModel

    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    private var issues: [SetupIssue] { model.issues }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    hero
                    if issues.isEmpty { practice } else { fixes }
                    Text("Two ways to talk").font(.title3.bold()).padding(.top, 4).accessibilityAddTraits(.isHeader)
                    ways
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.background)
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
        .tint(Theme.link)
    }

    private var header: some View {
        HStack {
            UttrLogo(color: Theme.link, grille: Theme.background).frame(width: 80)
            Spacer()
            NavigationLink("Settings") { SettingsView(model: model, accounts: accounts, pro: pro) }
                .buttonStyle(QuietButtonStyle())
        }
        .padding(.top, 8)
    }

    // MARK: - Hero

    private var hero: some View {
        let isReady = issues.isEmpty
        let needs = "Uttr needs \(issues.count == 1 ? "this" : "these") before you can dictate."
        return VStack(alignment: .leading) {
            Text(isReady ? "Ready to dictate" : issues.count == 1 ? "One thing left" : "\(issues.count) things left")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 180, alignment: .leading)
            Spacer(minLength: typeSize.isAccessibilitySize ? 24 : 110)
            Text(isReady ? "Switch to Uttr in any app and tap the uttr button." : needs)
                .font(.callout)
                .foregroundStyle(.white)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: isReady ? 280 : 230, alignment: .leading)
        .background {
            ZStack {
                Theme.sky
                if !typeSize.isAccessibilitySize { DuetArt(isAwake: isReady) }
                if typeSize.isAccessibilitySize {
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0.45), .init(color: Theme.hills[2], location: 0.45)],
                        startPoint: .top, endPoint: .bottom)
                } else {
                    Hills(rows: [
                        Hill(fromBottom: 124, swell: 16), Hill(fromBottom: 90, swell: 14),
                        Hill(fromBottom: 62, swell: 8),
                    ])
                }
            }
        }
        .clipShape(.rect(cornerRadius: 28))
    }

    // MARK: - Ready

    private var practice: some View {
        Button { model.visit(.tryIt) } label: {
            HStack(spacing: 14) {
                IconTile(symbol: "waveform", color: Theme.coralTile)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Practice").font(.headline)
                    Text("Try a sentence here first").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            }
            .padding(16)
            .background(Theme.card, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private var ways: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            way("Tap", "Speak, then tap the check mark", isHold: false)
            way("Hold", "Speak, then let go", isHold: true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func way(_ title: String, _ detail: String, isHold: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PressArt(isHold: isHold)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Something missing

    private var fixes: some View {
        VStack(spacing: 0) {
            ForEach(issues, id: \.self) { issue in
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, Theme.warning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.title)
                        Text(issue.detail).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 0)
                    if let action = issue.action {
                        Button(action) { fix(issue) }.buttonStyle(QuietButtonStyle()).fontWeight(.bold)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                if issue != issues.last { Divider().overlay(Theme.line).padding(.leading, 14) }
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }

    private func fix(_ issue: SetupIssue) {
        switch issue {
        case .key: model.visit(.key)
        case .consent(let provider):
            model.choose(provider)
            model.visit(.key)
        case .keychain: break
        case .microphone:
            if model.microphone == .denied { openURL.settings() } else { model.visit(.microphone) }
        case .keyboardNotSeen: model.visit(.keyboard)
        case .notTried: model.visit(.tryIt)
        }
    }
}

private extension SetupIssue {
    var title: String {
        switch self {
        case .key: "No API key"
        case .consent(let provider): "Send recordings to \(provider.displayName)?"
        case .keychain: "Can\u{2019}t read your API keys"
        case .microphone: "Microphone is off"
        case .keyboardNotSeen: "Keyboard not seen yet"
        case .notTried: "Not tried yet"
        }
    }

    var detail: String {
        switch self {
        case .key: "Add one from OpenAI or Meta"
        case .consent: "Uttr asks before using a new provider"
        case .keychain(let detail): detail
        case .microphone: "Uttr needs it to hear you"
        case .keyboardNotSeen: "Turn it on, then try it once"
        case .notTried: "Dictate one sentence to check it works"
        }
    }

    var action: String? {
        switch self {
        case .consent: "Review"
        case .keychain: nil
        case .notTried: "Try it"
        default: "Fix"
        }
    }
}
