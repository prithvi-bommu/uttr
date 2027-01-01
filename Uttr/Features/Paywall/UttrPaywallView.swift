import SwiftUI

struct UttrPaywallView: View {
    let paymentGateway: any PaymentGateway
    var onDismiss: (() -> Void)?

    @State private var model: PaywallModel

    init(paymentGateway: any PaymentGateway, onDismiss: (() -> Void)? = nil) {
        self.paymentGateway = paymentGateway
        self.onDismiss = onDismiss
        _model = State(initialValue: PaywallModel(paymentGateway: paymentGateway))
    }

    private var hasPremiumAccess: Bool {
        paymentGateway.subscriptionStatus.hasPremiumAccess
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headline
                if let plan = model.planAwaitingSignIn {
                    signInPrompt(for: plan)
                } else {
                    planList
                }
                if paymentGateway.minutes.isOffered {
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No API key? Use Uttr minutes")
                            .font(.title2.bold())
                        if paymentGateway.account.state.account != nil {
                            MinutesBalanceView(minutes: paymentGateway.minutes)
                        }
                        MinutesOfferView(model: model)
                    }
                }
                if model.checkoutStarted {
                    waitingNotice
                }
                if let errorMessage = model.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                footnote
            }
            .padding(24)
        }
        .frame(minWidth: 440, minHeight: 540)
        .task { await model.load() }
        .onDisappear { model.abandonSignIn() }
        .onChange(of: paymentGateway.minutes.status?.paidSeconds) { old, new in
            if model.packCheckoutStarted, let old, let new, new > old { onDismiss?() }
        }
        .onChange(of: hasPremiumAccess) { _, unlocked in
            if unlocked { onDismiss?() }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { onDismiss?() }
            }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Use your own API key")
                .font(.largeTitle.bold())
            Text("""
                Uttr Pro unlocks cloud transcription, AI Cleanup and AI Content with \
                your own key from OpenAI, Anthropic, Gemini or Meta.
                """)
                .foregroundStyle(.secondary)
            Text("Your provider charges you separately for what you use.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var planList: some View {
        if model.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 120)
        } else if model.products.isEmpty {
            Text("Plans are unavailable right now. Please try again later.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(spacing: 10) {
                ForEach(model.products) { product in
                    planRow(product)
                }
            }
        }
    }

    private func planRow(_ product: SubscriptionProduct) -> some View {
        Button {
            Task { await model.choose(product) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.plan.displayName)
                        .font(.headline)
                    if let trial = product.trialDuration {
                        Text("\(trial) free trial")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.localizedPrice)
                        .font(.headline)
                    Text("per \(product.localizedPeriod)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
    }

    private func signInPrompt(for product: SubscriptionProduct) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in to continue with the \(product.plan.displayName) plan")
                .font(.headline)
            Text("Your subscription belongs to your account, so it works on your other Macs too.")
                .font(.caption)
                .foregroundStyle(.secondary)
            SignInButtons(state: model.account.state) { method in
                Task { await model.signIn(with: method) }
            }
            Button("Back to plans") { model.abandonSignIn() }
                .buttonStyle(.link)
        }
    }

    private var waitingNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Finish checkout in your browser", systemImage: "safari")
                .font(.headline)
            Text("""
                After paying, your browser brings you back to Uttr. If it \
                doesn’t, choose Restore in Settings → Subscription.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private var footnote: some View {
        Text("Checkout happens in your browser. Uttr never sees your payment details.")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
