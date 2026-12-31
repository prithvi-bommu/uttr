import AppKit
import SwiftUI

/// Says Uttr must be reopened before the shortcut works, and does it.
struct RelaunchNotice: View {
    let setupReturns: Bool

    var body: some View {
        VStack(spacing: 8) {
            Text(BlockResolution.relaunchMessage(setupReturns: setupReturns))
                .multilineTextAlignment(.center)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button("Quit & Reopen Uttr") { AppRelaunch.relaunch() }
        }
    }
}

@MainActor
enum AppRelaunch {
    /// Starts a new copy and quits this one only once that has worked.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in NSApplication.shared.terminate(nil) }
        }
    }
}
