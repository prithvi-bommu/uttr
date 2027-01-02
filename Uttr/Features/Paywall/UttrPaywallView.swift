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
                PlansOfferView(model: model)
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

    private var footnote: some View {
        Text("Checkout happens in your browser. Uttr never sees your payment details.")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
