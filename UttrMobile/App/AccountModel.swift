import Foundation
import Observation

/// What the Account screen shows and does. Dictation never depends on it.
@MainActor
@Observable
final class AccountModel {
    private(set) var message: String?
    private(set) var isBusy = false

    private let service: any AccountService

    init(service: any AccountService) {
        self.service = service
    }

    /// Tests run inside the app, and must not touch the owner's real sign-in or purchases.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static func liveService() -> any AccountService {
        isTesting ? SupabaseAccountService.isolated() : SupabaseAccountService()
    }

    var state: AccountState { service.state }

    var summary: String {
        switch state {
        case .restoring: ""
        case .signedOut, .signingIn: "Not signed in"
        case .signedIn(let account): account.email ?? "Signed in"
        }
    }

    /// Sign-ins that do not open this account yet.
    var unconnected: [SignInMethod] {
        guard let account = state.account else { return [] }
        return SignInMethod.allCases.filter { !account.connected.contains($0) }
    }

    func restore() async {
        await service.restore()
    }

    func signIn(with method: SignInMethod) async {
        await run { try await self.service.signIn(with: method) }
    }

    func connect(_ method: SignInMethod) async {
        await run {
            try await self.service.connect(method)
            self.message = "\(method.displayName) is connected. Either sign-in now opens this account."
        }
    }

    func signOut() async {
        await run { await self.service.signOut() }
    }

    func deleteAccount() async {
        await run {
            try await self.service.deleteAccount()
            self.message = "Your account was deleted."
        }
    }

    private func run(_ action: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            try await action()
        } catch AccountError.cancelled, AccountLinkError.cancelled {
            return
        } catch AccountDeletionError.activeSubscription {
            message = "Uttr Pro will still renew, so nothing was deleted. Cancel it first: in the App Store if you "
                + "bought it on iPhone, or in Uttr on your Mac, in Settings, Subscription. Then delete your account."
        } catch {
            message = error.localizedDescription
        }
    }
}
