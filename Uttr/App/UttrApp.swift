import SwiftUI

@main
struct UttrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var env = AppEnvironment.shared
    @State private var permissionAlert: PermissionAlertInfo?

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                appState: env.appState,
                configStore: env.configStore,
                coordinator: env.transcriptionCoordinator,
                metrics: env.dictationMetrics,
                permissionService: env.permissionService,
                paymentGateway: env.paymentGateway,
                updater: env.updaterService
            )
        } label: {
            // The label renders in the status bar at launch, so this is the
            // reliable first-run hook (menu content only appears on click).
            if !AppEnvironment.isUnitTesting {
                MenuBarLabel(
                    appState: env.appState, configStore: env.configStore,
                    permissionService: env.permissionService)
            }
        }

        Settings {
            SettingsView(
                store: env.configStore,
                appState: env.appState,
                permissionService: env.permissionService,
                paymentGateway: env.paymentGateway,
                onBeginCapture: { env.beginShortcutCapture() },
                onCancelCapture: { env.cancelShortcutCapture() },
                transcriptionCoordinator: env.transcriptionCoordinator,
                onTranscriptionChanged: { env.configureTranscription() },
                onStartAtLoginChanged: { env.applyStartAtLogin($0) },
                onAIConfigChanged: { env.applyAIHotkey() },
                onPreviewIndicator: { env.previewIndicator() },
                updater: env.updaterService
            )
        }

        Window("Uttr Diagnostics", id: "diagnostics") {
            DiagnosticsView(metrics: env.dictationMetrics)
        }
        .windowResizability(.contentSize)

        Window("Uttr Setup", id: "onboarding") {
            OnboardingView(
                permissionService: env.permissionService,
                store: env.configStore,
                appState: env.appState,
                coordinator: env.transcriptionCoordinator,
                onBeginCapture: { env.beginShortcutCapture() },
                onCancelCapture: { env.cancelShortcutCapture() },
                onComplete: {
                    try? env.configStore.update {
                        $0.hasCompletedOnboarding = true
                        $0.onboardingStep = nil
                    }
                    NSApplication.shared.keyWindow?.close()
                }
            )
        }
        .windowResizability(.contentSize)
        .windowStyle(.titleBar)
    }
}
