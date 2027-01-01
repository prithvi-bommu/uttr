import AppKit

/// What to tell the customer after a checkout return or redemption link
/// reaches Uttr. Without this the outcome was silent: a menu-bar app gave
/// no sign that payment had (or had not) unlocked Uttr Pro.
enum PurchaseFeedback {
    struct Message: Equatable {
        let title: String
        let body: String
        let isError: Bool
        /// Adds a button that switches dictation to minutes.
        var offersMinutes = false
    }

    /// nil for URLs that are not purchase related, which stay silent.
    static func message(for outcome: RedemptionOutcome) -> Message? {
        switch outcome {
        case .notForThisApp, .notRedemptionLink:
            return nil
        case .granted:
            return Message(
                title: "Uttr Pro is active",
                body: "Thanks for subscribing. Add your API key in Settings \u{2192} API Keys to use "
                    + "cloud transcription, AI Cleanup and AI Content.",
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
        case .minutesAdded, .minutesPending, .minutesReturnedSignedOut:
            return packMessage(for: outcome)
        case .returnedWhileSignedOut:
            return Message(
                title: "Sign in to use Uttr Pro",
                body: "Sign in with the account you bought it with, in Settings \u{2192} Subscription.",
                isError: false)
        }
    }

    private static func packMessage(for outcome: RedemptionOutcome) -> Message? {
        switch outcome {
        case .minutesAdded(let seconds, let switched):
            let balance = "Your bought balance is now \(MinutesModel.text(forSeconds: seconds))."
            return Message(
                title: "Minutes added",
                body: balance + (switched
                    ? " Dictation now uses them."
                    : " Dictation still uses your own API key."),
                isError: false, offersMinutes: !switched)
        case .minutesPending:
            return Message(
                title: "Waiting for your payment to be confirmed",
                body: "If you didn\u{2019}t finish checkout, ignore this. If you paid, your minutes "
                    + "appear in Settings \u{2192} Subscription once it is confirmed.",
                isError: false)
        case .minutesReturnedSignedOut:
            return Message(
                title: "Sign in to check your minutes",
                body: "Sign in with the account you started checkout with, in Settings "
                    + "\u{2192} Subscription.",
                isError: false)
        default:
            return nil
        }
    }

    /// Brings Uttr forward (it has no Dock icon) and shows the message.
    @MainActor
    static func present(_ outcome: RedemptionOutcome, useMinutes: () -> Void = {}) {
        guard let message = message(for: outcome) else { return }
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.body
        alert.alertStyle = message.isError ? .warning : .informational
        if message.offersMinutes {
            alert.addButton(withTitle: "Use Uttr Minutes")
            alert.addButton(withTitle: "Keep My API Key")
            if alert.runModal() == .alertFirstButtonReturn { useMinutes() }
        } else {
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}
