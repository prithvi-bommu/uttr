import SwiftUI

struct SubscriptionSettingsView: View {
    let paymentGateway: any PaymentGateway
    @State private var showPaywall = false
    @State private var model: AccountSectionModel

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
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
                Section("Premium Features") {
                    Label("AI Content Writing", systemImage: "wand.and.stars")
                    Label("Cloud Text Polish", systemImage: "sparkles")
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

                if let url = paymentGateway.subscriptionManagementURL {
                    Section {
                        Button("Manage Subscription") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } else {
                Section {
                    Button("Upgrade to Uttr Pro") {
                        showPaywall = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            accountSection
        }
        .formStyle(.grouped)
        .padding()
        .sheet(isPresented: $showPaywall) {
            UttrPaywallView(
                paymentGateway: paymentGateway,
                onDismiss: { showPaywall = false }
            )
        }
    }

    private var statusTitle: String {
        paymentGateway.subscriptionStatus.displayName
    }

    private var statusSubtitle: String {
        switch paymentGateway.subscriptionStatus {
        case .free:
            "Upgrade to unlock AI Content and Cloud Text Polish"
        case .trial(let expires):
            "Trial ends \(expires.formatted(date: .abbreviated, time: .omitted))"
        case .subscribed(let plan, _, let willRenew):
            "\(plan.displayName) plan\(willRenew ? "" : " — cancels at period end")"
        case .expired:
            "Your subscription has expired"
        case .grace:
            "There's a billing issue — please update your payment method"
        case .lifetime:
            "All premium features unlocked forever"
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

    private var accountSection: some View {
        Section("Account") {
            if let account = model.account.state.account {
                LabeledContent("Signed in with \(account.method.displayName)") {
                    Text(account.email ?? "No email shared")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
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
        }
    }
}
