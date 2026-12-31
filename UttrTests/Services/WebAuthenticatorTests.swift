import AuthenticationServices
import Foundation
import Testing
@testable import Uttr

/// A second resume would crash the test run, which is what these guard against.
@Suite("Web sign-in resumes once", .timeLimit(.minutes(1)))
struct WebAuthenticatorTests {
    private let callback = URL(filePath: "/callback")

    @Test("a failed start wins over a completion that follows it")
    func startFailureFirst() async {
        await #expect(throws: AccountError.failed) {
            _ = try await withCheckedThrowingContinuation { continuation in
                let once = OnceContinuation<URL>(continuation)
                once.resume(with: .failure(AccountError.failed))
                SystemWebAuthenticator.completion(once)(callback, nil)
            }
        }
    }

    @Test("a completion wins over the failed start that follows it")
    func completionFirst() async throws {
        let url = try await withCheckedThrowingContinuation { continuation in
            let once = OnceContinuation<URL>(continuation)
            SystemWebAuthenticator.completion(once)(callback, nil)
            once.resume(with: .failure(AccountError.failed))
        }
        #expect(url == callback)
    }

    @Test("completions racing from other threads resume once")
    func concurrent() async throws {
        let url = try await withCheckedThrowingContinuation { continuation in
            let complete = SystemWebAuthenticator.completion(OnceContinuation(continuation))
            DispatchQueue.global().async {
                DispatchQueue.concurrentPerform(iterations: 100) { _ in complete(callback, nil) }
            }
        }
        #expect(url == callback)
    }

    @Test("closing the sheet is a cancel")
    func cancelled() async {
        await #expect(throws: AccountError.cancelled) {
            _ = try await withCheckedThrowingContinuation { continuation in
                SystemWebAuthenticator.completion(OnceContinuation(continuation))(
                    nil, ASWebAuthenticationSessionError(.canceledLogin))
            }
        }
    }
}
