import AppKit
import AuthenticationServices

/// Opens a sign-in page and returns the URL it redirects back to.
@MainActor
protocol WebAuthenticating: Sendable {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

/// The system sign-in sheet. It receives the callback itself, so that URL does
/// not normally reach `AppDelegate`.
@MainActor
final class SystemWebAuthenticator: NSObject, WebAuthenticating, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        // A menu-bar app is not active on its own, and the sheet needs to be.
        NSApp.activate(ignoringOtherApps: true)
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            // A session that fails to start may also call its completion handler.
            let once = OnceContinuation(continuation)
            let session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(callbackScheme),
                completionHandler: Self.completion(once))
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                once.resume(with: .failure(AccountError.failed))
            }
        }
    }

    /// The system calls this off the main thread, so it must not be isolated to
    /// the main actor.
    nonisolated static func completion(
        _ once: OnceContinuation<URL>
    ) -> @Sendable (URL?, (any Error)?) -> Void {
        { url, error in
            if let url {
                once.resume(with: .success(url))
            } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                once.resume(with: .failure(AccountError.cancelled))
            } else {
                once.resume(with: .failure(AccountError.failed))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey }
            ?? NSWindow()
    }
}
