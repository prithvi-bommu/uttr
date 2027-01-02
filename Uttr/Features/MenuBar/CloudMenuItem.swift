import Foundation

/// The menu's one line about cloud dictation: what someone without it can get,
/// or how much they have left. Both choices, minutes and plans, are on the page
/// it opens, so it never names only one of them.
enum CloudMenuItem: Equatable {
    case tryFree
    case get
    case minutesLeft(String)

    /// `minutes` is nil while minutes are not shown to this person.
    /// `offersPacks` is true when the menu already has "Get More Minutes…".
    init?(
        hasPlan: Bool, minutes: MinutesStatus?, offersPacks: Bool = false, now: Date = Date()
    ) {
        if let seconds = minutes?.usableSeconds(at: now), seconds > 0 {
            self = .minutesLeft(MinutesModel.text(forSeconds: seconds))
        } else if hasPlan || offersPacks {
            return nil
        } else if minutes?.trialOffer != nil {
            self = .tryFree
        } else {
            self = .get
        }
    }

    var title: String {
        switch self {
        case .tryFree: "\u{2726} Try Cloud Dictation Free\u{2026}"
        case .get: "\u{2726} Get Cloud Dictation\u{2026}"
        case .minutesLeft(let amount): "\(amount) left"
        }
    }
}
