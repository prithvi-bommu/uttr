import SwiftUI

struct SubscriptionSettingsView: View {
    let paymentGateway: any PaymentGateway
    @State private var model: AccountSectionModel
    @State private var confirmingDeletion = false
    @State private var purchases: PaywallModel

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
        _purchases = State(initialValue: PaywallModel(paymentGateway: paymentGateway))
        _model = State(initialValue: AccountSectionModel(paymentGateway: paymentGateway))
    }

    var body: some View {
        Form {
            Section("Current Plan") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusTitle)
                            .font(.headline)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    statusBadge
                }
            }

            if paymentGateway.subscriptionStatus.hasPremiumAccess {
                Section("Works with your own API key") {
                    Label("Cloud transcription", systemImage: "waveform")
                    Label("AI Cleanup", systemImage: "sparkles")
                    Label("AI Content", systemImage: "wand.and.stars")
                }

                if let date = paymentGateway.subscriptionStatus.expirationDate {
                    Section("Details") {
                        HStack {
                            Text(renewalLabel)
                            Spacer()
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    manageSubscription
                }
                if paymentGateway.minutes.isShown {
                    Section("Uttr minutes") { minutesContent }
                }
            } else {
                choices
            }

            accountSection

            // Last, and in its own section, so it is not mistaken for Sign Out.
            if model.account.state.account != nil {
                deletionSection
            }
        }
        .formStyle(.grouped)
        .padding()
        .task(id: paymentGateway.subscriptionStatus.displayName) {
            await paymentGateway.refreshManagementURL()
        }
        // On opening, and again for whoever signs in.
        .task(id: model.account.state.account?.id) {
            await purchases.load()
        }
        .onChange(of: paymentGateway.minutes.status?.paidSeconds) { old, new in
            if let old, let new, new > old { purchases.packArrived() }
        }
        .onDisappear { purchases.abandonSignIn() }
        .alert("Delete your Uttr account?", isPresented: $confirmingDeletion) {
            Button("Delete Account", role: .destructive) {
                Task { await model.deleteAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.deletionWarning)
        }
    }

    /// Minutes first: most people have no API key. Without minutes on offer,
    /// only the plans.
    @ViewBuilder
    private var choices: some View {
        if paymentGateway.minutes.isShown {
            Section {
                choiceTitle("Uttr minutes", detail: "No API key needed.", symbol: "clock")
                minutesContent
            } header: {
                Text("Choose how to use cloud dictation")
            }
        }
        Section {
            choiceTitle(
                "Your own API key",
                detail: "Uttr Pro unlocks unlimited cloud transcription, AI Cleanup and AI Content with your "
                    + "own key from OpenAI, Anthropic, Gemini or Meta. Your provider charges you separately.",
                symbol: "key")
            PlansOfferView(model: purchases)
        } header: {
            if !paymentGateway.minutes.isShown { Text("Cloud dictation") }
        } footer: {
            Text("Checkout happens in your browser. Uttr never sees your payment details.")
        }
    }

    private func choiceTitle(_ title: String, detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    @ViewBuilder
    private var minutesContent: some View {
        MinutesBalanceView(minutes: paymentGateway.minutes)
        if paymentGateway.minutes.isOffered {
            MinutesOfferView(model: purchases)
        }
    }

    private var statusTitle: String {
        paymentGateway.subscriptionStatus.hasPremiumAccess
            ? "Uttr Pro: your own API key" : paymentGateway.subscriptionStatus.displayName
    }

    private var statusSubtitle: String {
        switch paymentGateway.subscriptionStatus {
        case .free:
            "Dictation on your Mac is free."
        case .trial(let expires):
            "Trial ends \(expires.formatted(date: .abbreviated, time: .omitted))"
        case .subscribed(let plan, _, let willRenew):
            "\(plan.displayName) plan\(willRenew ? "" : " — cancels at period end")"
        case .expired:
            "Your subscription has expired"
        case .grace:
            "There's a billing issue — please update your payment method"
        case .lifetime:
            "Unlocked forever"
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        if paymentGateway.subscriptionStatus.hasPremiumAccess {
            Text("Active")
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.green.opacity(0.15), in: Capsule())
                .foregroundStyle(.green)
        } else {
            Text("Free")
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    private var renewalLabel: String {
        if case .trial = paymentGateway.subscriptionStatus {
            return "Trial ends:"
        }
        if case .subscribed(_, _, let willRenew) = paymentGateway.subscriptionStatus {
            return willRenew ? "Renews:" : "Expires:"
        }
        return "Expires:"
    }

    @ViewBuilder
    private var manageSubscription: some View {
        if let url = paymentGateway.subscriptionManagementURL {
            Button("Manage Subscription") {
                NSWorkspace.shared.open(url)
            }
        } else if paymentGateway.subscriptionStatus != .lifetime {
            Text("To cancel, use the manage link in your subscription email.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var deletionSection: some View {
        Section {
            Button("Delete Account\u{2026}", role: .destructive) {
                confirmingDeletion = true
            }
            .disabled(model.isBusy)
        }
    }

    private var accountSection: some View {
        Section("Account") {
            if let account = model.account.state.account {
                LabeledContent("Signed in with \(account.method.displayName)") {
                    Text(account.email ?? "No email shared")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("Connected") {
                    Text(SignInMethod.allCases.filter(account.connected.contains)
                        .map(\.displayName).joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
                ForEach(SignInMethod.allCases.filter { !account.connected.contains($0) }, id: \.self) { method in
                    Button("Connect \(method.displayName)\u{2026}") {
                        Task { await model.connect(method) }
                    }
                    .disabled(model.isBusy)
                }
                HStack {
                    Button("Restore Purchase") {
                        Task { await model.restore() }
                    }
                    .disabled(model.isRestoring)
                    Spacer()
                    Button("Sign Out") {
                        Task { await model.signOut() }
                    }
                    .disabled(model.isBusy)
                }
            } else {
                Text("Already subscribed? Sign in to restore it. Dictation needs no account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SignInButtons(state: model.account.state) { method in
                    Task { await model.signIn(with: method) }
                }
            }

            if let message = model.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // A failed payment can block deletion while the plan shows as Free.
            if model.mustCancelFirst, !paymentGateway.subscriptionStatus.hasPremiumAccess {
                manageSubscription
            }
        }
    }
}
