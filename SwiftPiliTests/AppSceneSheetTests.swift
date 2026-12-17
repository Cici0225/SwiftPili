import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct AppSceneSheetTests {
    private final class SheetWindowHost: UIViewController {
        private(set) var appeared = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            appeared = true
        }
    }

    private func withWindow(_ test: @MainActor (UIWindow, AppSceneSheets, AppCoordinator, UserDefaults) async throws -> Void) async throws {
        let suite = "AppSceneSheetTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = SheetWindowHost()
        window.rootViewController = host
        window.isHidden = false
        let app = AppCoordinator(playbackHookProvider: { nil })
        let sheets = AppSceneSheets(coordinator: app, defaults: defaults, animated: false) {
            LoginPageController { _ in LoginPanelController() }
        }
        defer {
            sheets.detach()
            window.isHidden = true
            defaults.removePersistentDomain(forName: suite)
        }
        try await waitForTransition { host.appeared }
        try await test(window, sheets, app, defaults)
    }

    private func root(_ window: UIWindow) -> UIViewController? {
        (window.rootViewController?.presentedViewController as? UINavigationController)?.viewControllers.first
    }

    private func waitForTransition(until ready: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready())
    }

    private func waitForPresenter(_ controller: UIViewController) async throws {
        try await waitForTransition {
            controller.viewIfLoaded?.window != nil && !controller.isBeingPresented
                && controller.transitionCoordinator == nil && controller.presentedViewController == nil
        }
    }

    @Test func setupPrecedesLoginAndOnlyCurrentRequestCanCloseIt() async throws {
        try await withWindow { window, sheets, app, defaults in
            app.presentLogin()
            sheets.update(window: window, enabled: false)
            #expect(root(window) == nil)
            sheets.update(window: window, enabled: true)
            let wizard = try #require(root(window) as? SetupWizardPageController)
            sheets.update(window: window, enabled: true)
            #expect(root(window) === wizard)
            wizard.skip()
            try await waitForTransition { root(window) is LoginPageController }
            #expect(defaults.bool(forKey: SetupWizardPolicy.completedStorageKey))
            let first = try #require(root(window) as? LoginPageController)
            let stale = try #require(first.onLogin)
            #expect(first.navigationItem.leftBarButtonItem != nil)
            app.presentLogin()
            let request = try #require(app.loginPresentation?.id)
            sheets.update(window: window, enabled: true)
            try await waitForTransition { root(window) != nil && root(window) !== first }
            let second = try #require(root(window) as? LoginPageController)
            #expect(second !== first && first.panel == nil)
            stale()
            #expect(app.loginPresentation?.id == request && root(window) === second)
            second.onLogin?()
            try await waitForTransition { app.loginPresentation == nil }
            #expect(app.loginPresentation == nil && root(window) == nil && second.panel == nil)
        }
    }

    @Test func tearingDownWindowDoesNotFinishSetup() async throws {
        try await withWindow { window, sheets, _, defaults in
            sheets.update(window: window, enabled: true)
            let page = try #require(root(window) as? SetupWizardPageController)
            let nav = try #require(page.navigationController)
            try await waitForPresenter(nav)
            let child = UIViewController()
            nav.present(child, animated: false)
            #expect(nav.presentedViewController === child)
            sheets.detach()
            page.skip()
            try await waitForTransition { window.rootViewController?.presentedViewController == nil }
            #expect(window.rootViewController?.presentedViewController == nil)
            #expect(child.presentingViewController == nil)
            #expect(!page.canEdit && page.onDismiss == nil)
            #expect(!defaults.bool(forKey: SetupWizardPolicy.completedStorageKey))
        }
    }

    @Test func resetClosesLoginAndChildButKeepsThePresentingCover() async throws {
        try await withWindow { window, sheets, app, defaults in
            defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
            let host = try #require(window.rootViewController)
            let cover = UIViewController()
            cover.modalPresentationStyle = .fullScreen
            try await waitForPresenter(host)
            host.present(cover, animated: false)
            try await waitForPresenter(cover)
            app.presentLogin()
            sheets.update(window: window, enabled: true)
            try await waitForTransition { cover.presentedViewController is UINavigationController }
            let nav = try #require(cover.presentedViewController as? UINavigationController)
            try await waitForPresenter(nav)
            let page = try #require(nav.viewControllers.first as? LoginPageController)
            let child = UINavigationController(rootViewController: UIViewController())
            nav.present(child, animated: false)
            #expect(nav.presentedViewController === child)

            app.resetForAccountChange()
            sheets.update(window: window, enabled: true)
            try await waitForTransition { page.onLogin == nil }
            #expect(host.presentedViewController === cover)
            #expect(cover.presentedViewController == nil && child.presentingViewController == nil)
            #expect(page.panel == nil && page.onLogin == nil)
            try await waitForPresenter(cover)
            host.dismiss(animated: false)
            try await waitForPresenter(host)
        }
    }

    @Test func cancelledSwipeReconcilesReplacementWithoutAnotherUpdate() async throws {
        try await withWindow { window, sheets, app, defaults in
            defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
            app.presentLogin()
            sheets.update(window: window, enabled: true)
            let first = try #require(root(window) as? LoginPageController)
            let presentation = try #require(first.navigationController?.presentationController)
            try await waitForPresenter(presentation.presentedViewController)
            // Leave the sheet attached and omit didDismiss to simulate a reversed swipe.
            sheets.presentationControllerWillDismiss(presentation)
            app.presentLogin()
            let replacement = try #require(app.loginPresentation?.id)
            sheets.update(window: window, enabled: true)
            #expect(root(window) === first)
            try await waitForTransition { root(window) != nil && root(window) !== first }
            let second = try #require(root(window) as? LoginPageController)
            #expect(second !== first && first.onLogin == nil)
            sheets.presentationControllerDidDismiss(presentation)
            #expect(root(window) === second && app.loginPresentation?.id == replacement)
        }
    }

    @Test func detachDoesNotDismissAnUnrelatedReplacement() async throws {
        try await withWindow { window, sheets, app, defaults in
            defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
            app.presentLogin()
            sheets.update(window: window, enabled: true)
            let host = try #require(window.rootViewController)
            let page = try #require(root(window) as? LoginPageController)
            try await waitForPresenter(try #require(page.navigationController))
            host.dismiss(animated: false)
            try await waitForPresenter(host)
            let unrelated = UIViewController()
            host.present(unrelated, animated: false)
            try await waitForPresenter(unrelated)
            sheets.detach()
            #expect(host.presentedViewController === unrelated)
            #expect(page.onLogin == nil && app.loginPresentation != nil)
        }
    }

    @Test func accountResetRetiresTheLoginPanel() async throws {
        try await withWindow { window, sheets, app, defaults in
            defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
            app.presentLogin()
            sheets.update(window: window, enabled: true)
            let page = try #require(root(window) as? LoginPageController)
            app.resetForAccountChange()
            sheets.update(window: window, enabled: true)
            try await waitForTransition { page.onLogin == nil }
            #expect(page.panel == nil && page.onLogin == nil && root(window) == nil)
        }
    }
}
