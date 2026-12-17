import UIKit

/// A window owns its sheets even when changing accounts replaces the root content.
@MainActor
final class AppSceneSheets: NSObject, UIAdaptivePresentationControllerDelegate {
    private let coordinator: AppCoordinator
    private let defaults: UserDefaults
    private let makeLogin: () -> LoginPageController
    private let animated: Bool
    private weak var window: UIWindow?
    private weak var sheetPresenter: UIViewController?
    private var navigation: UINavigationController?
    private var loginID: UUID?
    private var transitioning = false
    private var closeRequested = false
    private var enabled = false

    init(coordinator: AppCoordinator, defaults: UserDefaults = .standard, animated: Bool = true,
         makeLogin: @escaping () -> LoginPageController = { LoginPageController() }) {
        self.coordinator = coordinator
        self.defaults = defaults
        self.animated = animated
        self.makeLogin = makeLogin
    }

    func update(window: UIWindow?, enabled: Bool) {
        self.window = window
        self.enabled = enabled
        reconcile()
    }

    private func reconcile() {
        guard !transitioning else { return }
        if let navigation {
            if closeRequested || (loginID != nil && loginID != coordinator.loginPresentation?.id) {
                close(navigation)
            }
            return
        }
        let needsSetup = !defaults.bool(forKey: SetupWizardPolicy.completedStorageKey)
        guard enabled, needsSetup || coordinator.loginPresentation != nil,
              let window, var presenter = window.rootViewController else { return }
        // A regular-width detail cover can own the visible navigation stack.
        while let child = presenter.presentedViewController { presenter = child }
        if let transition = presenter.transitionCoordinator {
            if transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
                Task { @MainActor in self?.reconcile() }
            }) { return }
        }
        guard presenter.viewIfLoaded?.window === window, !presenter.isBeingDismissed,
              !(presenter is UIAlertController) else { return }
        let nav = UINavigationController()
        let finish: () -> Void = { [weak self, weak nav] in
            guard let self, let nav, self.navigation === nav else { return }
            self.closeRequested = true
            self.reconcile()
        }
        if needsSetup {
            let page = SetupWizardPageController(settings: SetupWizardPreferences(defaults: defaults))
            page.onDismiss = finish
            nav.setViewControllers([page], animated: false)
        } else if let request = coordinator.loginPresentation {
            loginID = request.id
            let page = makeLogin()
            page.title = String(localized: "Login")
            page.navigationItem.largeTitleDisplayMode = .never
            page.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel,
                primaryAction: UIAction { _ in finish() })
            page.onLogin = finish
            nav.setViewControllers([page], animated: false)
            nav.view.backgroundColor = .systemBackground
        } else { return }
        nav.view.tintColor = .biliAccent
        nav.presentationController?.delegate = self
        navigation = nav
        transitioning = true
        presenter.present(nav, animated: animated) { [weak self, weak nav] in
            guard let self, let nav, self.navigation === nav else { return }
            self.sheetPresenter = nav.presentingViewController
            self.transitioning = false
            self.reconcile()
        }
        // UIKit can forward presentation to an ancestor. Detach can precede completion.
        if navigation === nav { sheetPresenter = nav.presentingViewController }
    }

    private func close(_ nav: UINavigationController) {
        guard !transitioning, navigation === nav else { return }
        transitioning = true
        Self.dismiss(nav, from: sheetPresenter, animated: animated) { [weak self] in
            guard let self, self.navigation === nav else { return }
            guard nav.presentingViewController == nil else {
                self.transitioning = false
                return
            }
            self.finish(nav)
        }
    }

    private static func dismiss(_ nav: UINavigationController, from presenter: UIViewController?,
                                animated: Bool, completion: @escaping @MainActor () -> Void) {
        guard let presenter, nav.presentingViewController === presenter,
              presenter.presentedViewController === nav else {
            completion()
            return
        }
        // Let an in-flight child presentation or dismissal settle before removing the stack.
        var top: UIViewController = nav
        while let child = top.presentedViewController { top = child }
        if let transition = top.transitionCoordinator ?? nav.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { [weak presenter] _ in
               Task { @MainActor in
                   Self.dismiss(nav, from: presenter, animated: animated, completion: completion)
               }
           }) { return }
        // Dismissing nav itself would only remove its presented child.
        presenter.dismiss(animated: animated) { completion() }
    }

    func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        guard let nav = navigation, presentationController.presentedViewController === nav,
              !transitioning else { return }
        transitioning = true
        // DidDismiss never fires for a cancelled swipe. Recheck after UIKit restores the stack.
        let settled = { @MainActor [weak self, weak nav] in
            guard let self, let nav, self.navigation === nav else { return }
            self.transitioning = false
            if nav.presentingViewController == nil {
                self.finish(nav)
            } else {
                self.reconcile()
            }
        }
        if let transition = nav.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { _ in
               Task { @MainActor in settled() }
           }) { return }
        Task { @MainActor in settled() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let nav = presentationController.presentedViewController as? UINavigationController else { return }
        finish(nav)
    }

    private func finish(_ nav: UINavigationController) {
        guard navigation === nav else { return }
        if let loginID {
            if coordinator.loginPresentation?.id == loginID { coordinator.loginPresentation = nil }
        } else if !defaults.bool(forKey: SetupWizardPolicy.completedStorageKey) {
            defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
        }
        retire(nav)
        reconcile()
    }

    private func retire(_ nav: UINavigationController) {
        navigation = nil
        sheetPresenter = nil
        transitioning = false
        closeRequested = false
        loginID = nil
        nav.presentationController?.delegate = nil
        (nav.viewControllers.first as? LoginPageController)?.tearDown()
        (nav.viewControllers.first as? SetupWizardPageController)?.tearDown()
    }

    func detach() {
        enabled = false
        window = nil
        guard let navigation else { return }
        let presenter = sheetPresenter
        retire(navigation)
        Self.dismiss(navigation, from: presenter, animated: false) {}
    }
}
