import SwiftUI

/// The guided setup: welcome, key, microphone, keyboard, and trying it.
struct SetupView: View {
    let model: SetupModel
    let step: SetupStep

    var body: some View {
        Group {
            switch step {
            case .welcome: WelcomeStep(model: model)
            case .key: KeyStep(model: model)
            case .microphone: MicrophoneStep(model: model)
            case .keyboard: KeyboardStep(model: model)
            case .tryIt: TryItStep(model: model)
            }
        }
        .background(Theme.background)
    }
}

/// An illustration on top, then a title, the step's content, and its buttons.
struct StepPage<Art: View, Content: View, Buttons: View>: View {
    let model: SetupModel
    let step: SetupStep
    let title: String
    let message: String
    /// The illustration's share of the screen.
    let artShare: Double
    let hills: [Hill]
    @ViewBuilder let art: Art
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { screen in
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    StepBar(model: model, step: step)
                    // Very large text needs the room more than the picture does.
                    if !typeSize.isAccessibilitySize {
                        art.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .frame(height: typeSize.isAccessibilitySize ? nil : screen.size.height * artShare)
                .clipped()
                .background {
                    ZStack {
                        Theme.sky
                        if !typeSize.isAccessibilitySize { Hills(rows: hills) }
                    }
                    .ignoresSafeArea(edges: .top)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        StepTitle(title: title, message: message)
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 22)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
                VStack(spacing: 4) { buttons }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
            }
        }
    }
}

struct StepTitle: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title.bold()).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text(message).foregroundStyle(Theme.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Back, and how far along setup is.
struct StepBar: View {
    let model: SetupModel
    let step: SetupStep

    var body: some View {
        HStack(spacing: 12) {
            Button("Back", action: model.back).buttonStyle(QuietButtonStyle())
            if model.isVisiting {
                Spacer()
            } else {
                HStack(spacing: 6) {
                    ForEach(1...SetupStep.count, id: \.self) { number in
                        Capsule().fill(number <= step.number ? Theme.action : Theme.hills[0]).frame(height: 6)
                    }
                }
                .accessibilityHidden(true)
                Text("Step \(step.number) of \(SetupStep.count)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .padding(.top, 4)
    }
}

// MARK: - Welcome

private struct WelcomeStep: View {
    let model: SetupModel

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            // Very large text needs the room more than the picture does.
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    UttrLogo(color: .white, grille: Theme.hills[2]).frame(width: 130)
                    words
                }
                .padding(28)
            }
            .background(Theme.hills[2])
        } else {
            illustrated
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Talk.\nYour words appear.")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text("Uttr is a keyboard with a microphone. Use it in Messages, Mail or almost any app.")
                .foregroundStyle(Theme.onHills)
            Button("Set up Uttr", action: model.next)
                .buttonStyle(MainButtonStyle(fill: .white, text: Color(hex: 0x3B2A86)))
                .padding(.top, 14)
            Text("You will need an OpenAI or Meta API key.")
                .font(.subheadline)
                .foregroundStyle(Theme.onHills)
                .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var illustrated: some View {
        GeometryReader { screen in
            VStack(spacing: 0) {
                // A smaller phone shows less of the picture.
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 14) {
                        UttrLogo().frame(width: 262)
                        VoiceWaves().frame(height: 80)
                        TypedMessage().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    VStack(spacing: 10) {
                        UttrLogo().frame(width: 200)
                        VoiceWaves().frame(height: 64)
                    }
                    UttrLogo().frame(width: 150)
                }
                .padding(.top, screen.size.height * 0.05)
                .padding(.bottom, 100)
                .frame(maxHeight: .infinity, alignment: .top)
                words
                    .padding(.top, 30)
                    .padding(.bottom, 12)
                    .background {
                        // The front hill's crest stays just above the words.
                        GeometryReader { words in
                            let crest = words.size.height + screen.safeAreaInsets.bottom
                            Hills(rows: [
                                Hill(fromBottom: crest + 110, swell: 40), Hill(fromBottom: crest + 56, swell: 34),
                                Hill(fromBottom: crest, swell: 26),
                            ])
                            .frame(width: screen.size.width, height: crest + 140)
                            .offset(x: -28, y: -140)
                        }
                    }
            }
            .padding(.horizontal, 28)
        }
        .background(Theme.sky)
    }
}

/// A message writing itself, one word at a time.
private struct TypedMessage: View {
    private static let words = ["On", "my", "way,", "save", "me", "a", "seat!"]

    var body: some View {
        Moving(restingTime: 3) { time in
            let shown = Int((time.truncatingRemainder(dividingBy: 6) - 0.2) / 0.25)
            Self.words.enumerated().reduce(Text("")) { text, word in
                let isShown = word.offset <= shown
                return Text("\(text)\(Text(word.element).foregroundStyle(isShown ? Theme.onAction : .clear)) ")
            }
        }
        .modifier(Bubble(isMine: true))
        .accessibilityHidden(true)
    }
}

/// A chat bubble.
struct Bubble: ViewModifier {
    let isMine: Bool

    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(isMine ? Theme.onAction : Theme.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                isMine ? Theme.action : Theme.card,
                in: .rect(
                    topLeadingRadius: 22, bottomLeadingRadius: isMine ? 22 : 6, bottomTrailingRadius: isMine ? 6 : 22,
                    topTrailingRadius: 22))
    }
}

// MARK: - Key

private struct KeyStep: View {
    let model: SetupModel
    @State private var draft = ""

    private var provider: CloudTranscriptionProvider { model.provider }

    var body: some View {
        StepPage(
            model: model, step: .key, title: "Add your key",
            message: "Uttr uses your own key to turn speech into text. One is enough.", artShare: 0.31,
            hills: [Hill(fromBottom: 94, swell: 18), Hill(fromBottom: 46, swell: 13), Hill(fromBottom: 18, swell: 8)]
        ) {
            ViewThatFits(in: .vertical) {
                KeyArt(check: model.keyCheck).padding(.bottom, 14)
                KeyArt(check: model.keyCheck, scale: 0.7).padding(.bottom, 8)
            }
        } content: {
            Picker("Provider", selection: Binding(get: { provider }, set: { model.choose($0) })) {
                Text("OpenAI").tag(CloudTranscriptionProvider.openAI)
                Text("Meta").tag(CloudTranscriptionProvider.meta)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            field
            explanation
        } buttons: {
            buttons
        }
        .onChange(of: provider) { draft = "" }
        .sensoryFeedback(trigger: model.keyCheck) { _, new in
            switch new {
            case .saved: .success
            case .rejected: .error
            default: nil
            }
        }
    }

    @ViewBuilder private var field: some View {
        HStack {
            if model.keyCheck == .saved {
                Text("Key saved").foregroundStyle(Theme.ink)
                Spacer()
                Button("Replace") { draft = ""; model.replaceKey() }.buttonStyle(QuietButtonStyle())
            } else {
                SecureField("Paste your \(provider.displayName) key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { model.submit(draft) }
                    .disabled(model.keyCheck == .checking)
                if draft.isEmpty {
                    // Apple's button: pasting this way asks no permission.
                    PasteButton(payloadType: String.self) { pasted in
                        guard let key = pasted.first else { return }
                        Task { @MainActor in draft = key; model.submit(key) }
                    }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.indigoTile)
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 56)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).stroke(edge, lineWidth: 2) }
    }

    private var edge: Color {
        switch model.keyCheck {
        case .saved: Theme.good
        case .rejected: Theme.bad
        default: Theme.line
        }
    }

    @ViewBuilder private var explanation: some View {
        switch model.keyCheck {
        case .empty:
            if let url = provider.keyProvider.keysPageURL {
                VStack(alignment: .leading, spacing: 4) {
                    Link("Get a key from \(provider.displayName)", destination: url)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.link)
                        .frame(minHeight: 44)
                    Text("Set a spending limit there, then come back.").foregroundStyle(Theme.secondary)
                }
            }
        case .checking:
            Text("Checking with \(provider.displayName)\u{2026}").foregroundStyle(Theme.secondary)
        case .rejected:
            Text("\(provider.displayName) didn\u{2019}t accept this key. Copy the whole key and paste it again.")
                .foregroundStyle(Theme.bad)
        case .unchecked(let detail):
            Text(detail).foregroundStyle(Theme.bad)
        case .saved:
            VStack(alignment: .leading, spacing: 5) {
                Text("Send recordings to \(provider.displayName)?").font(.headline).foregroundStyle(Theme.ink)
                Text(
                    "When you dictate, your recording goes to \(provider.displayName) with your key. "
                        + "Their terms and privacy policy apply. Uttr has no server and never receives it."
                )
                .font(.callout)
                .foregroundStyle(Theme.secondary)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.keyCheck {
        case .saved:
            Button("Agree and continue", action: model.agree).buttonStyle(MainButtonStyle())
        case .unchecked:
            Button("Try again") { model.submit(draft) }.buttonStyle(MainButtonStyle()).disabled(draft.isEmpty)
            if model.canSaveUnchecked {
                Button("Save without checking", action: model.saveKey).buttonStyle(QuietButtonStyle())
            }
        case .empty, .rejected, .checking:
            if draft.isEmpty || model.keyCheck == .checking {
                Text("Your key stays in this iPhone\u{2019}s Keychain.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .frame(minHeight: 54)
            } else {
                Button("Check key") { model.submit(draft) }.buttonStyle(MainButtonStyle())
            }
        }
    }
}

// MARK: - Microphone

private struct MicrophoneStep: View {
    let model: SetupModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        StepPage(
            model: model, step: .microphone, title: "Allow the microphone",
            message: "Uttr listens only while you dictate. You start it and you stop it.", artShare: 0.5,
            hills: [Hill(fromBottom: 180, swell: 26), Hill(fromBottom: 120, swell: 20), Hill(fromBottom: 62, swell: 14)]
        ) {
            MicrophoneArt(isOn: model.microphone != .denied).padding(.top, 14)
        } content: {
            if model.microphone == .denied {
                Text("The microphone is off. Turn it on in Settings, then come back here.")
                    .foregroundStyle(Theme.bad)
            }
        } buttons: {
            switch model.microphone {
            case .allowed:
                Button("Continue", action: model.next).buttonStyle(MainButtonStyle())
            case .denied:
                Button("Open Settings") { openURL.settings() }.buttonStyle(MainButtonStyle())
            case .notAsked:
                Button("Allow microphone") { Task { await model.requestMicrophone() } }
                    .buttonStyle(MainButtonStyle())
            }
        }
    }
}

// MARK: - Keyboard

private struct KeyboardStep: View {
    let model: SetupModel
    @Environment(\.openURL) private var openURL
    /// Kept with the scene: iPhone closes the app when these switches change.
    @SceneStorage("wentToSettings") private var wentToSettings = false

    var body: some View {
        StepPage(
            model: model, step: .keyboard, title: "Turn on the keyboard",
            message: "iPhone only lets you do this yourself, in Settings.", artShare: 0.36,
            hills: [Hill(fromBottom: 200, swell: 22), Hill(fromBottom: 130, swell: 18), Hill(fromBottom: 52, swell: 12)]
        ) {
            SwitchesArt().padding(.top, 8)
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                instruction(1, "Tap **Keyboards**")
                instruction(2, "Turn on **Uttr**")
                instruction(3, "Turn on **Allow Full Access**")
            }
            if wentToSettings {
                Text("Settings didn\u{2019}t open on Uttr? Go to Apps, then Uttr.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
            }
            Text(
                "Full Access lets the keyboard use the microphone and reach \(model.provider.displayName). "
                    + "Uttr does not record or send what you type."
            )
            .font(.subheadline)
            .foregroundStyle(Theme.secondary)
        } buttons: {
            // After the trip to Settings, moving on is the likely next tap.
            if wentToSettings {
                Button("I\u{2019}ve turned both on", action: model.next).buttonStyle(MainButtonStyle())
                Button("Open Settings", action: openSettings).buttonStyle(QuietButtonStyle())
            } else {
                Button("Open Settings", action: openSettings).buttonStyle(MainButtonStyle())
                Button("I\u{2019}ve turned both on", action: model.next).buttonStyle(QuietButtonStyle())
            }
        }
    }

    private func openSettings() {
        wentToSettings = true
        openURL.settings()
    }

    private func instruction(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(minWidth: 28, minHeight: 28)
                .background(Theme.sky, in: .circle)
            Text(text)
        }
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .combine)
    }
}

extension OpenURLAction {
    /// Uttr's own page in the Settings app.
    @MainActor func settings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { self(url) }
    }
}
