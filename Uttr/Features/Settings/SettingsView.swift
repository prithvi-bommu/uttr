import SwiftUI

struct SettingsView: View {
    @State private var store: ConfigurationStore
    private let appState: AppState
    private let permissionService: PermissionChecking
    private let paymentGateway: any PaymentGateway
    private let onBeginCapture: () -> Void
    private let onCancelCapture: () -> Void
    private let transcriptionCoordinator: TranscriptionCoordinator?
    private let onTranscriptionChanged: (() -> Void)?
    private let onStartAtLoginChanged: ((Bool) -> Bool)?
    private let onAIConfigChanged: (() -> Void)?
    private let onPreviewIndicator: (() -> Void)?
    private let updater: UpdaterServicing?
    @Bindable private var navigator: SettingsNavigator

    init(
        store: ConfigurationStore,
        appState: AppState,
        permissionService: PermissionChecking,
        paymentGateway: any PaymentGateway,
        onBeginCapture: @escaping () -> Void,
        onCancelCapture: @escaping () -> Void,
        transcriptionCoordinator: TranscriptionCoordinator? = nil,
        onTranscriptionChanged: (() -> Void)? = nil,
        onStartAtLoginChanged: ((Bool) -> Bool)? = nil,
        onAIConfigChanged: (() -> Void)? = nil,
        onPreviewIndicator: (() -> Void)? = nil,
        updater: UpdaterServicing? = nil,
        navigator: SettingsNavigator
    ) {
        self._store = State(initialValue: store)
        self.appState = appState
        self.permissionService = permissionService
        self.paymentGateway = paymentGateway
        self.onBeginCapture = onBeginCapture
        self.onCancelCapture = onCancelCapture
        self.transcriptionCoordinator = transcriptionCoordinator
        self.onTranscriptionChanged = onTranscriptionChanged
        self.onStartAtLoginChanged = onStartAtLoginChanged
        self.onAIConfigChanged = onAIConfigChanged
        self.onPreviewIndicator = onPreviewIndicator
        self.updater = updater
        self.navigator = navigator
    }

    /// Settings tabs, in order: each has one job.
    enum Tab: Hashable {
        case general, transcription, cleanup, aiContent, apiKeys, permissions, privacy, subscription
    }

    var body: some View {
        TabView(selection: $navigator.tab) {
            GeneralSettingsView(
                store: store,
                appState: appState,
                onBeginCapture: onBeginCapture,
                onCancelCapture: onCancelCapture,
                onStartAtLoginChanged: onStartAtLoginChanged,
                onPreviewIndicator: onPreviewIndicator,
                updater: updater
            )
            .tabItem { Label("General", systemImage: "gear") }
            .tag(Tab.general)

            TranscriptionSettingsView(
                store: store,
                coordinator: transcriptionCoordinator,
                paymentGateway: paymentGateway,
                onSelectionChanged: onTranscriptionChanged,
                onOpenAPIKeys: openAPIKeys
            )
            .tabItem { Label("Transcription", systemImage: "waveform") }
            .tag(Tab.transcription)

            CleanupSettingsView(store: store, paymentGateway: paymentGateway, onOpenAPIKeys: openAPIKeys)
                .tabItem { Label("Cleanup", systemImage: "sparkles") }
                .tag(Tab.cleanup)

            AIContentSettingsView(
                store: store, paymentGateway: paymentGateway,
                onConfigChanged: onAIConfigChanged, onOpenAPIKeys: openAPIKeys)
                .tabItem { Label("AI Content", systemImage: "wand.and.stars") }
                .tag(Tab.aiContent)

            APIKeysSettingsView(store: store)
                .tabItem { Label("API Keys", systemImage: "key") }
                .tag(Tab.apiKeys)

            PermissionsSettingsView(permissionService: permissionService)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
                .tag(Tab.permissions)

            PrivacySettingsView()
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
                .tag(Tab.privacy)

            SubscriptionSettingsView(paymentGateway: paymentGateway)
                .tabItem { Label("Subscription", systemImage: "creditcard") }
                .tag(Tab.subscription)
        }
        .frame(minWidth: 620, minHeight: 520)
    }

    private func openAPIKeys() {
        navigator.tab = .apiKeys
    }
}
