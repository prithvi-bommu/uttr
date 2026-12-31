import AuthenticationServices
import UIKit

/// Opens a sign-in page and returns the URL it redirects back to.
@MainActor
protocol WebAuthenticating: Sendable {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

/// The system sign-in sheet. The Mac app has its own, on AppKit; both open the
/// same page, so a person reaches the same account from either.
@MainActor
final class SystemWebAuthenticator: NSObject, WebAuthenticating, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            // A session that fails to start may also call its completion handler.
            let once = OnceContinuation(continuation)
            let session = ASWebAuthenticationSession(
                url: url, callback: .customScheme(callbackScheme), completionHandler: Self.completion(once))
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { once.resume(with: .failure(AccountError.failed)) }
        }
    }

    /// The system may call this off the main thread.
    nonisolated private static func completion(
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
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
    }
}
