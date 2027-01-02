import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppEnvironment.isUnitTesting else { return }
        DockIcon.apply(showInDock: AppEnvironment.shared.configStore.settings.showInDock)
    }

    /// Clicking the Dock icon, or opening Uttr again while it runs: brings back
    /// the window that is open, or opens Settings. Never `true`, which lets
    /// SwiftUI pick a window to open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !WindowFocus.focusOpenWindow() {
            AppEnvironment.shared.settingsNavigator.openSettings()
        }
        return false
    }

    /// Routes checkout returns (`uttr://purchase-complete?redeem_url=…`) and
    /// RevenueCat redemption links to the payment gateway, then tells the
    /// customer the result. Uttr's root scene is a `MenuBarExtra` and the app
    /// is `LSUIElement`, so SwiftUI's `.onOpenURL` is not a reliable delivery
    /// point — this is.
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                let outcome = await AppEnvironment.shared.paymentGateway.handleCallbackURL(url)
                AppEnvironment.shared.presentPurchase(outcome)
            }
        }
    }
}
