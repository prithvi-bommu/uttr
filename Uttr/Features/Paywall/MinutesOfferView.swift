import SwiftUI

/// Buying minutes, starting the free trial and choosing to use them. Shown
/// only while the server says minutes are available.
struct MinutesOfferView: View {
    let model: PaywallModel

    private var minutes: MinutesModel { model.minutes }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("""
                Pay once, no subscription. Minutes cover dictation and text cleanup, \
                not AI Content, and need an internet connection. Your recording goes \
                through Uttr\u{2019}s server to OpenAI.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let pack = model.packAwaitingSignIn {
                signInPrompt(for: pack)
            } else {
                if let offer = minutes.status?.trialOffer {
                    trialButton(offer)
                }
                ForEach(minutes.packs) { pack in
                    packRow(pack)
                }
            }

            if model.packCheckoutStarted {
                Label(
                    "Finish checkout in your browser. Your minutes appear after you pay.",
                    systemImage: "safari")
                    .font(.caption)
            }
            if minutes.offersSwitch {
                HStack {
                    Text("Dictation still uses your own API key.")
                        .font(.caption)
                    Button("Use Uttr Minutes") { minutes.useMinutes() }
                        .controlSize(.small)
                }
            }
            if let message = model.minutesErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func trialButton(_ offer: MinutesTrialOffer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Try \(MinutesModel.text(forSeconds: offer.seconds)) free") {
                Task { await minutes.startTrial() }
            }
            .disabled(minutes.isStartingTrial)
            Text("No payment. Use them within \(offer.hours) hours of starting.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func packRow(_ pack: MinutePack) -> some View {
        Button {
            Task { await model.choose(pack) }
        } label: {
            HStack {
                Text("\(pack.minutes.formatted()) minutes")
                    .font(.headline)
                Spacer()
                Text(pack.displayPrice)
                    .font(.headline)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        // An outline, which stays visible when the window is not in front.
        .overlay {
            if pack.highlighted == true {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private func signInPrompt(for pack: MinutePack) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in to buy \(pack.minutes.formatted()) minutes")
                .font(.headline)
            Text("Minutes belong to your account.")
                .font(.caption)
                .foregroundStyle(.secondary)
            SignInButtons(state: model.account.state) { method in
                Task { await model.signIn(with: method) }
            }
            Button("Back") { model.abandonSignIn() }
                .buttonStyle(.link)
        }
    }
}

/// What is left on the signed-in account.
struct MinutesBalanceView: View {
    let minutes: MinutesModel

    var body: some View {
        if minutes.account.state.account == nil {
            Text("Sign in to see your minutes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let status = minutes.status {
            LabeledContent("Minutes left", value: MinutesModel.text(forSeconds: status.paidSeconds))
            if let trial = Self.trialLine(for: status) {
                LabeledContent("Free trial", value: trial)
            }
            if !minutes.isOffered {
                Text("Couldn\u{2019}t refresh. This is the last balance Uttr saw.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Your balance isn\u{2019}t available right now.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    static func trialLine(for status: MinutesStatus, now: Date = Date()) -> String? {
        switch status.trialState {
        case .active:
            guard let expires = status.trialExpiresAt else {
                return "\(MinutesModel.text(forSeconds: status.trialSeconds)) left"
            }
            guard expires > now else { return "Ended" }
            return "\(MinutesModel.text(forSeconds: status.trialSeconds)) left, until "
                + expires.formatted(date: .abbreviated, time: .shortened)
        case .usedUp: return "Used up"
        case .expired: return "Ended"
        case .notStarted, nil: return nil
        }
    }
}
