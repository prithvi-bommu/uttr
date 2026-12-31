import EntitlementKitCore
import StoreKit
import SwiftUI

/// Buy, restore and manage Uttr Pro.
struct ProView: View {
    let model: ProModel
    let accounts: AccountModel

    @State private var selected = ProPlan.Length.annual
    @State private var isManaging = false

    private var plan: ProPlan? { model.plans.first { $0.length == selected } ?? model.plans.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if model.status.hasAccess { active } else { offer }
                links
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Uttr Pro")
        .safeAreaInset(edge: .bottom) { bottomBar }
        .disabled(model.isBusy)
        .overlay { if model.isBusy || model.isLoadingPlans { ProgressView().controlSize(.large) } }
        .task(id: model.isSignedIn) { await model.load() }
        .manageSubscriptionsSheet(isPresented: $isManaging)
        .onChange(of: model.message) {
            if let message = model.message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    // MARK: - Not subscribed

    @ViewBuilder
    private var offer: some View {
        Text("One subscription for your iPhone and Mac.").foregroundStyle(Theme.secondary)
        VStack(alignment: .leading, spacing: 16) {
            benefit("mic.fill", Theme.coralTile, "Dictation in any app", "With your own OpenAI or Meta key.")
            benefit("sparkles", Theme.indigoTile, "AI Cleanup", "Removes filler words and fixes punctuation.")
            benefit("laptopcomputer", Theme.grayTile, "Uttr Pro on your Mac", "Sign in on both with the same account.")
        }
        if !model.plans.isEmpty {
            VStack(spacing: 10) {
                ForEach(model.plans) { plan in
                    PlanCard(plan: plan, isSelected: plan == self.plan) { selected = plan.length }
                }
            }
        } else if !model.isLoadingPlans {
            Button("Try again") { Task { await model.load() } }.buttonStyle(MainButtonStyle())
        }
        Text("Your AI provider charges you separately for what you use. That is not part of the price.")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
    }

    private func benefit(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Always in view, so that no message is missed.
    @ViewBuilder
    private var bottomBar: some View {
        if model.message != nil || !model.status.hasAccess {
            VStack(spacing: 8) {
                if let message = model.message {
                    Text(message)
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(Theme.card, in: .rect(cornerRadius: 16))
                }
                if !model.status.hasAccess {
                    if let plan {
                        Button("Subscribe for \(plan.priceAndPeriod)") { Task { await model.purchase(plan) } }
                            .buttonStyle(MainButtonStyle())
                        Text("Renews automatically. Cancel any time in the App Store.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button("Restore purchases") { Task { await model.restore() } }.buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .background(Theme.background)
        }
    }

    // MARK: - Subscribed

    @ViewBuilder
    private var active: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Uttr Pro is active", systemImage: "checkmark.seal.fill").font(.title2.bold())
            if let detail { Text(detail).foregroundStyle(Theme.secondary) }
        }
        if model.isFromAppStore {
            Button("Manage subscription") { isManaging = true }.buttonStyle(MainButtonStyle())
        } else if case .lifetime = model.status {
            EmptyView()
        } else {
            Text("This subscription is managed in Uttr on your Mac, in Settings, Subscription.")
        }
        if !model.isSignedIn {
            Text("To use Uttr Pro on your Mac too, sign in here and there with the same account.")
        }
    }

    private var detail: String? {
        func day(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }
        return switch model.status {
        case .trial(let date): "Trial ends \(day(date))."
        case .subscribed(_, let date, let renews): "\(renews ? "Renews" : "Ends") \(day(date))."
        case .grace: "There is a problem with your payment. Update it to keep Uttr Pro."
        case .free, .expired, .lifetime: nil
        }
    }

    // MARK: - Links

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.isSignedIn {
                NavigationLink(model.status.hasAccess ? "Sign in" : "Already have Uttr Pro? Sign in") {
                    AccountView(model: accounts)
                }
            }
            if let terms = URL(string: "https://uttr.stream/terms.html") {
                Link("Terms of Service", destination: terms)
            }
            NavigationLink("Privacy") { PrivacyView() }
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.horizontal, -8)
    }
}

private struct PlanCard: View {
    let plan: ProPlan
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Theme.action : Theme.switchOff)
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name).font(.subheadline).foregroundStyle(Theme.secondary)
                    Text(plan.priceAndPeriod).font(.headline).foregroundStyle(Theme.ink)
                }
                Spacer()
                if let perMonth = plan.pricePerMonth {
                    Text("\(perMonth) a month").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Theme.card, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? Theme.action : Theme.line, lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
