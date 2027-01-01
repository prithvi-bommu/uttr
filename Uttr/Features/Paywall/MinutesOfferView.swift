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
                    "Finish checkout in your browser.",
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

/// What the balance says, the same wherever it is shown.
struct MinutesSummary: Equatable {
    struct PackNote: Equatable {
        let title: String
        let detail: String
    }

    /// Everything usable now: bought, plus an unexpired trial.
    let total: String
    /// Its parts, only while there are free minutes among them.
    var breakdown: [String] = []
    var trialReady: String?
    var pack: PackNote?
    /// When the words above next change by themselves.
    var nextChange: Date?

    init(
        status: MinutesStatus, due: MinutesModel.DuePack? = nil,
        startedTrialSeconds: Int? = nil, now: Date = Date()
    ) {
        total = MinutesModel.text(forSeconds: status.usableSeconds(at: now))
        var changes: [Date] = []

        let free = status.usableTrialSeconds(at: now)
        if free > 0 {
            var line = Self.free(free)
            if let expires = status.trialExpiresAt {
                line += ", until " + expires.formatted(.dateTime.month(.abbreviated).day().hour().minute())
                changes.append(expires)
            }
            breakdown = [line, Self.bought(status.paidSeconds)]
            // Only until some of them are used.
            if free == startedTrialSeconds { trialReady = "Your \(Self.free(free)) are ready." }
        }

        if let due, now < due.since.addingTimeInterval(PendingPacks.lifetime) {
            let size = MinutesModel.text(forSeconds: due.seconds)
            let givenUp = due.since.addingTimeInterval(PendingPacks.stillComingFor)
            let help = "If you didn\u{2019}t finish checkout, there\u{2019}s nothing to do. "
                + "If you paid, email support@uttr.stream with your receipt."
            if now < givenUp {
                pack = PackNote(
                    title: due.anotherArrived
                        ? "Another \(size) you checked out haven\u{2019}t arrived yet"
                        : "Your \(size) haven\u{2019}t arrived yet",
                    detail: "They appear here once your payment goes through.")
                changes.append(givenUp)
            } else {
                // Checkout may have been abandoned, so no payment is assumed.
                pack = PackNote(
                    title: due.anotherArrived
                        ? "Another \(size) you checked out haven\u{2019}t arrived"
                        : "The \(size) from your last checkout haven\u{2019}t arrived",
                    detail: help)
                changes.append(due.since.addingTimeInterval(PendingPacks.lifetime))
            }
        }
        nextChange = changes.filter { $0 > now }.min()
    }

    /// "15 free minutes".
    private static func free(_ seconds: Int) -> String {
        MinutesModel.text(forSeconds: seconds).replacingOccurrences(of: " ", with: " free ")
    }

    private static func bought(_ seconds: Int) -> String {
        if seconds > 0, seconds < 60 { return "\(MinutesModel.text(forSeconds: seconds)) bought" }
        return "\((max(seconds, 0) / 60).formatted()) bought"
    }
}

/// What is left on the signed-in account.
struct MinutesBalanceView: View {
    let minutes: MinutesModel

    /// Set when the words are due to change with the window open.
    @State private var wokeAt = Date.distantPast

    var body: some View {
        if minutes.account.state.account == nil {
            Text("Sign in to see your minutes.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let status = minutes.status {
            balance(MinutesSummary(
                status: status, due: minutes.duePack,
                startedTrialSeconds: minutes.startedTrialSeconds, now: max(Date(), wokeAt)))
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

    private func balance(_ summary: MinutesSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Minutes left")
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(summary.total)
                    ForEach(summary.breakdown, id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let ready = summary.trialReady {
                Label(ready, systemImage: "checkmark.circle.fill")
                    .font(.callout)
            }
            if let pack = summary.pack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.title)
                        .font(.callout)
                    Text(pack.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: summary.nextChange) {
            guard let next = summary.nextChange else { return }
            // A moment past it, so that it has certainly passed.
            try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 0.5))
            if !Task.isCancelled { wokeAt = Date() }
        }
    }
}
