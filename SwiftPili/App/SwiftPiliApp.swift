import CoreSpotlight
import SwiftData
import UIKit

@MainActor
private enum AppStorageBootstrap {
    static let container: ModelContainer? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        ExperimentalSettingsStore.shared.bootstrap()
        ExperimentalDiagnosticsRuntime.applyPolicy()
        BuvidManager.ensureBuvid()
        CacheManager.apply()
        DownloadExportCoordinator.shared.configure(native: NativeMediaExportBackend())
        PlayerPlaybackPreferences.clearDebugOnlyPlaybackExperiments()
        do {
            return try AppStorageContainer.makeModelContainer()
        } catch {
            fatalError("Failed to create the model container: \(error)")
        }
    }()
}

final class AppSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var session: AppSceneSession?
    private var rootShell: RootShellController?
    private var probe: AppSceneWindowView?

    func scene(_ scene: UIScene, willConnectTo sceneSession: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = DivisionTrackingWindow(windowScene: scene)
        window.startTrackingDivision()
        self.window = window
        guard let container = AppStorageBootstrap.container else {
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            return
        }
        let session = AppSceneSession(currentAccount: { AccountManager.shared.identityRevision })
        self.session = session
        let root = AppKeyboardCommandController(session: session)
        let shell = RootShellController(modelContainer: container, session: session)
        self.rootShell = shell
        root.addChild(shell)
        shell.view.frame = root.view.bounds
        shell.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.view.addSubview(shell.view)
        shell.didMove(toParent: root)
        let probe = AppSceneWindowView(session: session) {
            AppProcessBootstrap.runIfNeeded(modelContainer: container)
            #if DEBUG
            SeekHarness.startIfRequested(coordinator: session.coordinator)
            #endif
        }
        self.probe = probe
        root.view.addSubview(probe)
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.scene(scene, openURLContexts: connectionOptions.urlContexts)
        for activity in connectionOptions.userActivities {
            self.scene(scene, continue: activity)
        }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard scene === window?.windowScene, let session else { return }
        for context in contexts {
            session.openSceneURL(context.url, account: AccountManager.shared.identityRevision)
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard scene === window?.windowScene, let session,
              [CSSearchableItemActionType, HandoffActivityManager.activityType, NSUserActivityTypeBrowsingWeb]
                .contains(userActivity.activityType) else { return }
        HandoffActivityManager.handleContinueUserActivity(userActivity, coordinator: session.coordinator)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        guard scene === window?.windowScene else { return }
        rootShell?.detach()
        rootShell = nil
        probe?.stop()
        probe = nil
        session = nil
        window = nil
    }
}

@MainActor
private enum AppProcessBootstrap {
    private static var hasStarted = false

    static func runIfNeeded(modelContainer: ModelContainer) {
        guard !hasStarted else { return }
        hasStarted = true
        ExperimentalDiagnosticsRuntime.activateScene()
        KeyboardAnimation.beginObserving()
        HangDiagnosticsReporter.start()
        DownloadLiveActivityCoordinator.shared.cleanupOrphanedActivitiesOnLaunch()
        DownloadManager.shared.container = modelContainer
        OfflineProgressStore.shared.container = modelContainer

        let allowDecoderPrewarm = ExperimentalSettingsPolicy.isAllowed(.decoderPrewarm)
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(600))
            CacheManager.cleanExpiredDiskCache()
            if allowDecoderPrewarm {
                VideoHardwareCapabilities.prewarm()
            }
            await MainActor.run {
                PlayerViewModel.prewarmPlaybackEngine()
                SmartCDNSelector.shared.launch()
            }
            await BuvidManager.syncServerBuvid()
            await BuvidManager.activateBuvid()
        }
    }
}
