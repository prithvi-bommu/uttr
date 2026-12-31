import SwiftUI

@main
struct UttrMobileApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// Setup until it is done, then home.
struct RootView: View {
    @State private var model = SetupModel()
    @State private var accounts: AccountModel
    @State private var pro: ProModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        let service = AccountModel.liveService()
        _accounts = State(initialValue: AccountModel(service: service))
        _pro = State(initialValue: ProModel.live(account: service))
    }

    var body: some View {
        ZStack {
            switch model.screen {
            case .setup(let step):
                SetupView(model: model, step: step).id(step).transition(.opacity)
            case .home:
                HomeView(model: model, accounts: accounts, pro: pro).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.screen)
        .task {
            pro.start()
            await accounts.restore()
        }
        // Keys, the microphone and the keyboard can change while away.
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            model.refresh()
            Task { await pro.followAccount() }
        }
    }
}
