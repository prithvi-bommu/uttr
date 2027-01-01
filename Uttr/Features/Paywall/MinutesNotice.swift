import AppKit

/// Why a dictation that should have used minutes did not, said once.
enum MinutesNotice {
    struct Message: Equatable {
        let title: String
        let body: String
        /// The way out is buying more.
        var offersPacks = false
    }

    static func message(for error: MinutesError, charged: Bool = false) -> Message {
        let fallback = " Uttr transcribed on this Mac instead."
        let counted = charged ? " The first part of this recording was counted." : ""
        func make(_ title: String, _ reason: String, offersPacks: Bool = false) -> Message {
            Message(title: title, body: reason + fallback + counted, offersPacks: offersPacks)
        }
        return switch error {
        case .noMinutes:
            make("You\u{2019}re out of Uttr minutes", "There are no minutes left.", offersPacks: true)
        case .notEnoughForRecording:
            make("Not enough Uttr minutes", "There aren\u{2019}t enough minutes left for a recording this long.",
                 offersPacks: true)
        case .accountLimit:
            make("Today\u{2019}s limit is reached",
                 "This account has used its Uttr minutes limit for today. It resets at midnight UTC.")
        case .serviceLimit:
            make("Uttr minutes are paused",
                 "Uttr has reached its spending limit for now. This isn\u{2019}t your account.")
        case .notAllowed:
            make("Uttr minutes aren\u{2019}t available", "Minutes aren\u{2019}t open to this account.")
        case .signedOut, .unauthorized:
            make("Sign in to use your minutes",
                 "Sign in again in Settings \u{2192} Subscription.")
        case .offline:
            make("No internet connection", "Uttr minutes need the internet.")
        case .timedOut:
            make("Uttr minutes took too long",
                 "The server didn\u{2019}t answer in time. If it finishes, the minutes are still counted.")
        case .badRequest, .invalidAudio, .notFound, .methodNotAllowed, .uploadTimeout,
             .duplicateRequest, .trialUsed, .tooLong, .transcriptionFailed, .unavailable, .unexpected:
            make("Uttr minutes didn\u{2019}t work", "The server couldn\u{2019}t transcribe this recording.")
        }
    }

    /// Buttons for the packs when buying would help. Returns the one chosen.
    @MainActor
    static func present(_ message: Message, packs: [MinutePack]) -> MinutePack? {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.body
        let offered = message.offersPacks ? packs.sorted { $0.minutes > $1.minutes } : []
        for pack in offered {
            alert.addButton(withTitle: "Buy \(pack.minutes.formatted()) Minutes \u{2013} \(pack.displayPrice)")
        }
        alert.addButton(withTitle: offered.isEmpty ? "OK" : "Not Now")
        let choice = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return offered.indices.contains(choice) ? offered[choice] : nil
    }
}
