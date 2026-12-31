import AppKit

/// What to tell the customer after a checkout return or redemption link
/// reaches Uttr. Without this the outcome was silent: a menu-bar app gave
/// no sign that payment had (or had not) unlocked Uttr Pro.
enum PurchaseFeedback {
    struct Message: Equatable {
        let title: String
        let body: String
        let isError: Bool
    }

    /// nil for URLs that are not purchase related, which stay silent.
    static func message(for outcome: RedemptionOutcome) -> Message? {
        switch outcome {
        case .notForThisApp, .notRedemptionLink:
            return nil
        case .granted:
            return Message(
                title: "Uttr Pro is active",
                body: "Thanks for subscribing. AI Content, AI Cleanup and Cloud transcription "
                    + "are now unlocked in Settings.",
                isError: false)
        case .redeemedWithoutAccess:
            return Message(
                title: "This purchase isn\u{2019}t for Uttr Pro",
                body: "The link was accepted, but it doesn\u{2019}t include Uttr Pro. "
                    + "Check that you bought an Uttr plan, or contact support.",
                isError: true)
        case .failed:
            return Message(
                title: "Couldn\u{2019}t activate Uttr Pro",
                body: "Your payment is safe. Open the activation link in the email RevenueCat sent "
                    + "to your billing address. Links expire after 60 minutes; an expired link "
                    + "sends you a new one.",
                isError: true)
        case .subscriptionPending:
            return Message(
                title: "No subscription yet",
                body: "If you just paid, it can take a minute to show. Then choose Restore "
                    + "in Settings \u{2192} Subscription.",
                isError: false)
        case .returnedWhileSignedOut:
            return Message(
                title: "Sign in to use Uttr Pro",
                body: "Sign in with the account you bought it with, in Settings \u{2192} Subscription.",
                isError: false)
        }
    }

    /// Brings Uttr forward (it has no Dock icon) and shows the message.
    @MainActor
    static func present(_ outcome: RedemptionOutcome) {
        guard let message = message(for: outcome) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.body
        alert.alertStyle = message.isError ? .warning : .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
