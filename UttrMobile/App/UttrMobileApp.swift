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
    @State private var accounts = AccountModel.live()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.screen {
            case .setup(let step):
                SetupView(model: model, step: step).id(step).transition(.opacity)
            case .home:
                HomeView(model: model, accounts: accounts).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.screen)
        .task { await accounts.restore() }
        // Keys, the microphone and the keyboard can change while away.
        .onChange(of: scenePhase) { if scenePhase == .active { model.refresh() } }
    }
}
