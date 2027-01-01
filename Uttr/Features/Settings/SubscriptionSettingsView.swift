import SwiftUI

struct SubscriptionSettingsView: View {
    let paymentGateway: any PaymentGateway
    @State private var showPaywall = false
    @State private var model: AccountSectionModel
    @State private var confirmingDeletion = false
    @State private var minutesModel: PaywallModel

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
        _minutesModel = State(initialValue: PaywallModel(paymentGateway: paymentGateway))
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
            } else {
                Section {
                    Button("Unlock Your Own API Key\u{2026}") {
                        showPaywall = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if paymentGateway.minutes.isShown {
                Section("Uttr minutes") {
                    MinutesBalanceView(minutes: paymentGateway.minutes)
                    if paymentGateway.minutes.isOffered {
                        MinutesOfferView(model: minutesModel)
                    }
                }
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
            await paymentGateway.minutes.refresh()
        }
        .onChange(of: paymentGateway.minutes.status?.paidSeconds) { old, new in
            if let old, let new, new > old { minutesModel.packArrived() }
        }
        .onDisappear { minutesModel.abandonSignIn() }
        .alert("Delete your Uttr account?", isPresented: $confirmingDeletion) {
            Button("Delete Account", role: .destructive) {
                Task { await model.deleteAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.deletionWarning)
        }
        .sheet(isPresented: $showPaywall) {
            UttrPaywallView(
                paymentGateway: paymentGateway,
                onDismiss: { showPaywall = false }
            )
        }
    }

    private var statusTitle: String {
        paymentGateway.subscriptionStatus.hasPremiumAccess
            ? "Uttr Pro: your own API key" : paymentGateway.subscriptionStatus.displayName
    }

    private var statusSubtitle: String {
        switch paymentGateway.subscriptionStatus {
        case .free:
            "On-device dictation. Uttr Pro lets you add your own API key for cloud and AI features."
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
