import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
    }

    /// Routes checkout returns (`uttr://purchase-complete?redeem_url=…`) and
    /// RevenueCat redemption links to the payment gateway, then tells the
    /// customer the result. Uttr's root scene is a `MenuBarExtra` and the app
    /// is `LSUIElement`, so SwiftUI's `.onOpenURL` is not a reliable delivery
    /// point — this is.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                let gateway = AppEnvironment.shared.paymentGateway
                let outcome = await gateway.handleCallbackURL(url)
                PurchaseFeedback.present(outcome) { gateway.minutes.useMinutes() }
            }
        }
    }
}
