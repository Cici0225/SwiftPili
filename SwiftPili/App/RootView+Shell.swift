import SwiftData
import SwiftUI
import UIKit

@MainActor
protocol NativePageInput {
    var host: UIKitHostEnvironment { get }
    func makePage() -> NativePage<Self>
}

typealias ShellRootPage = NativePage<ShellRootInput>

@MainActor
struct ShellRootInput: NativePageInput {
    let coordinator: AppCoordinator
    let environment: AppServiceEnvironment
    let history: MineHistorySession
    let motion: AppMotionPreferences
    let bottomInset: CGFloat
    let tab: AppTab
    let selected: Bool
    let scrollTick: Int

    var host: UIKitHostEnvironment {
        .init(isTabSelected: selected, scrollToTopTick: scrollTick, bottomSafeAreaInset: bottomInset,
              keyboardDismissMode: tab == .search ? .interactive : .onDrag)
    }

    func makePage() -> ShellRootPage {
        return switch tab {
        case .home: HomeRootPage.make(self)
        case .dynamics: DynamicsRootPage.make(self)
        case .live: LiveRootPage.make(self)
        case .mine: MineRootPage.make(self)
        case .search: SearchRootPage.make(self)
        }
    }
}

@MainActor
final class NativePage<Input: NativePageInput> {
    let controller: any UIKitCollectionControllable
    private var configure: ((Input) -> Void)?

    init<Controller: UIKitCollectionControllable>(_ controller: Controller,
                                                  update: @escaping (Controller, Input) -> Void) {
        self.controller = controller
        configure = { update(controller, $0) }
    }

    func apply(_ input: Input, initial: Bool = false) {
        guard let configure else { return }
        controller.applyHostEnvironment(input.host)
        configure(input)
        if !initial { controller.didFinishHostUpdate() }
    }

    func detach() {
        guard configure != nil else { return }
        configure = nil
        controller.tearDown()
    }
}

/// Keep the Mine table and its zoom source in the same readable column.
private final class WideMineColumn: UIViewController {
    let page: UIViewController
    private lazy var readableLimit = page.view.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.form)

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let panes = MinePageController.panes(safe: safe, division: view.activeVerticalDivision, rtl: false)
        let limit = panes == nil ? ReadableWidth.form : safe.width
        if readableLimit.constant != limit { readableLimit.constant = limit }
    }

    init(page: UIViewController) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.trackDivisionLayout()
        addChild(page)
        page.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page.view)
        let safe = view.safeAreaLayoutGuide
        let fill = page.view.widthAnchor.constraint(equalTo: safe.widthAnchor)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            page.view.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            page.view.topAnchor.constraint(equalTo: view.topAnchor),
            page.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            page.view.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            readableLimit, fill
        ])
        page.didMove(toParent: self)
    }
}

/// Route chrome shared by the shell stacks and the detail cover stack.
@MainActor
enum NativeRouteChrome {
    static func title(for route: Route) -> String? {
        switch route {
        case .search: return String(localized: "Search")
        case .messages: return String(localized: "Messages")
        case .downloads: return String(localized: "Downloads")
        case .musicInfo: return String(localized: "Music")
        case .chat(_, let name, _): return name
        case .momentDetail: return String(localized: "Moment")
        case .commentThread: return String(localized: "Thread")
        case .articleReader: return String(localized: "Article")
        default: return nil
        }
    }

    static func hidesBottomBar(for route: Route) -> Bool {
        switch route {
        case .chat, .momentDetail, .commentThread, .articleReader, .offlinePlayer, .offlinePager, .liveRoom,
             .bangumiDetail, .bangumiHistory, .videoDetail:
            return true
        default: return false
        }
    }

    /// Player routes hide the navigation bar and own the status bar.
    static func isPlayer(_ route: Route) -> Bool { PlayerScreenRoute(route: route) != nil }

    /// The controller form of `isPlayer(_:)` for a caller that has no route.
    static func isPlayerPage(_ controller: UIViewController?) -> Bool {
        controller is OfflinePlayerSessionController || controller is LiveRouteController
            || controller is BangumiRouteController || controller is VideoRouteController
    }
}

/// The sidebar owns a content-only stack. Player and detail routes are
/// presented by the scene's independent cover and must never be pushed here.
@MainActor
final class SidebarStackDriver: NSObject, UINavigationControllerDelegate {
    private struct RootBindKey: Equatable {
        let tab: AppTab
        let selected: Bool
        let isSceneActive: Bool
        let bottomInset: CGFloat
        let scrollTick: Int
        let reducesMotion: Bool
        let covers: CoverPresentation
        let horizontalSizeClass: UserInterfaceSizeClass?
        let colorScheme: ColorScheme
        let dynamicTypeSize: DynamicTypeSize
        let reduceTransparency: Bool
    }

    private struct EntryBindKey: Equatable {
        let route: Route
        let isSceneActive: Bool
        let bottomInset: CGFloat
        let scrollTick: Int
        let reducesMotion: Bool
        let covers: CoverPresentation
        let horizontalSizeClass: UserInterfaceSizeClass?
        let colorScheme: ColorScheme
        let dynamicTypeSize: DynamicTypeSize
        let reduceTransparency: Bool
    }

    private typealias Reconciler = RouteStackReconciler<Route, EntryBindKey, AppSceneSession.ShellPathRequest>

    private let reconciler = Reconciler()
    private var tabRoot: ShellRootPage?
    private var lastRootBindKey: RootBindKey?
    private var mineColumn: WideMineColumn?
    private var prefixController: UIViewController? { mineColumn ?? tabRoot?.controller }
    private var controllers: [UIViewController] { reconciler.allControllers(prefix: prefixController) }
    private weak var session: AppSceneSession?
    private weak var navigation: UINavigationController?
    private var request: AppSceneSession.ShellPathRequest?
    private var hidesRootBar = false
    private let handoffBinder = RouteStackHandoffBinder()

    func bind(_ nav: UINavigationController, session: AppSceneSession, row: SidebarDestination,
              request: AppSceneSession.ShellPathRequest, path: [Route], environment: AppServiceEnvironment,
              motion: AppMotionPreferences, bottom: CGFloat, downloads: DownloadsRouteState) {
        guard request.selection == .row(row) else { return }
        sync(nav, session: session, root: nil, request: request, routes: [row.root] + path,
             environment: environment, motion: motion, bottom: bottom, downloads: downloads)
    }

    func bind(_ nav: UINavigationController, session: AppSceneSession, tab: AppTab, history: MineHistorySession,
              request: AppSceneSession.ShellPathRequest, path: [Route], environment: AppServiceEnvironment,
              motion: AppMotionPreferences, bottom: CGFloat, downloads: DownloadsRouteState) {
        guard request.selection == .tab(tab) else { return }
        session.syncScrollTick()
        let selected = session.coordinator.shellSelection == request.selection
        let input = ShellRootInput(coordinator: session.coordinator, environment: environment, history: history,
                                   motion: motion, bottomInset: bottom, tab: tab,
                                   selected: selected, scrollTick: session.scrollTick(for: request.selection))
        sync(nav, session: session, root: input, request: request, routes: path,
             environment: environment, motion: motion, bottom: bottom, downloads: downloads)
    }

    private func sync(_ nav: UINavigationController, session: AppSceneSession, root: ShellRootInput?,
                      request: AppSceneSession.ShellPathRequest, routes: [Route], environment: AppServiceEnvironment,
                      motion: AppMotionPreferences, bottom: CGFloat, downloads: DownloadsRouteState) {
        if navigation !== nav {
            navigation = nav
            nav.delegate = self
            NativeShellPopGesture.attach(to: nav)
        }
        if reconciler.deferIfNeeded(in: nav, hasMountedControllers: !nav.viewControllers.isEmpty, action: {
            [weak self, weak nav, weak session] in
            guard let self, let nav, let session else { return }
            self.sync(nav, session: session, root: root, request: request, routes: routes,
                      environment: environment, motion: motion, bottom: bottom, downloads: downloads)
        }) {
            return
        }
        let occurrences: [DetailRouteOccurrence]
        if case .tab(let tab) = request.selection {
            occurrences = NavigationProjection.compactOccurrences(from: request.origin, tab: tab)
        } else {
            occurrences = []
        }
        let newRoot = root != nil && tabRoot == nil
        let currentCovers = CoverPresentationStore.shared.presentation
        let hasTabRoot = root != nil || tabRoot != nil

        let desired: [Reconciler.DesiredItem] = routes.enumerated().map { index, route in
            let currentScrollTick: Int
            if case .search = route, !hasTabRoot, index == 0 {
                currentScrollTick = session.scrollTick(for: request.selection)
            } else {
                currentScrollTick = 0
            }
            let entryKey = EntryBindKey(
                route: route,
                isSceneActive: environment.isSceneActive,
                bottomInset: bottom,
                scrollTick: currentScrollTick,
                reducesMotion: motion.reducesGeometry,
                covers: currentCovers,
                horizontalSizeClass: environment.horizontalSizeClass,
                colorScheme: environment.colorScheme,
                dynamicTypeSize: environment.dynamicTypeSize,
                reduceTransparency: environment.effectiveReduceTransparency
            )
            let position = occurrences.indices.contains(index) ? occurrences[index].position : nil
            return Reconciler.DesiredItem(
                key: route,
                route: route,
                bindKey: entryKey,
                resolveDestination: {
                    if route == .downloads {
                        return .downloads(downloads)
                    }
                    return NativeRouteDestination.stackPage(route, parent: environment.contentLinkContext,
                                                            position: position)
                },
                makeInput: { destination, _, _ in
                    NativeRouteInput(destination: destination, coordinator: session.coordinator,
                                     environment: environment, motion: motion, bottomInset: bottom,
                                     scrollTick: currentScrollTick,
                                     covers: currentCovers)
                },
                attachNativeDismiss: { [weak self, weak nav, weak session] input, controller, idx in
                    let depth = idx + (hasTabRoot ? 1 : 0)
                    input.nativeDismiss = { [weak self, weak nav, weak controller, weak session] in
                        // A retained page can regain the top position after a native pop.
                        // Use the driver's committed path, never a stale captured origin
                        // or a newer coordinator path that has not been bound to UIKit yet.
                        guard let self, let nav, let session, let controller, self.navigation === nav,
                              self.session === session, let current = self.request, !self.reconciler.isReturning,
                              nav.topViewController === controller, self.reconciler.entries.last?.controller === controller,
                              nav.viewIfLoaded?.window != nil, nav.presentedViewController == nil,
                              !nav.isBeingDismissed, !controller.isMovingFromParent,
                              depth > 0, current.origin.count == depth, nav.transitionCoordinator == nil else { return }
                        _ = session.applyShellReturn(Array(current.origin.prefix(depth - 1)), request: current)
                    }
                }
            )
        }

        let result = reconciler.reconcile(
            in: nav,
            prefixController: { self.prefixController },
            prefixChanged: newRoot,
            desired: desired,
            motion: motion,
            setsHidesBottomBarWhenPushed: true,
            shouldAnimate: { _, _, _ in
                nav.viewIfLoaded?.window != nil && nav.presentedViewController == nil
                    && !nav.isBeingDismissed && !motion.reducesGeometry && !nav.viewControllers.isEmpty
            },
            detachRetiredInReverse: false,
            beforeMutation: {
                self.session = session
                self.request = request
                // Only a regular-width iPad needs a root bar for sidebar controls.
                self.hidesRootBar = root != nil && !ShellNavigationPolicy.showsSidebar(
                    isPad: DeviceCapability.supportsSidebarNavigation,
                    isRegularWidth: environment.horizontalSizeClass == .regular
                )
                if let root {
                    let page = self.tabRoot ?? root.makePage()
                    self.tabRoot = page
                    if newRoot {
                        page.controller.navigationItem.largeTitleDisplayMode = .never
                        if root.tab == .mine {
                            self.mineColumn = WideMineColumn(page: page.controller)
                            self.mineColumn?.loadViewIfNeeded()
                        } else {
                            page.controller.title = NSLocalizedString(root.tab.titleKey, comment: "")
                        }
                    }
                    let rootKey = RootBindKey(
                        tab: root.tab, selected: root.selected,
                        isSceneActive: root.environment.isSceneActive,
                        bottomInset: root.bottomInset, scrollTick: root.scrollTick,
                        reducesMotion: root.motion.reducesGeometry, covers: currentCovers,
                        horizontalSizeClass: root.environment.horizontalSizeClass,
                        colorScheme: root.environment.colorScheme,
                        dynamicTypeSize: root.environment.dynamicTypeSize,
                        reduceTransparency: root.environment.effectiveReduceTransparency
                    )
                    if newRoot || self.lastRootBindKey != rootKey {
                        self.lastRootBindKey = rootKey
                        page.apply(root)
                    }
                }
            }
        )
        guard let result else { return }
        if (!result.didMutateStack || !result.didAnimate), let top = nav.topViewController {
            reconciler.updateNavigationBar(
                in: nav,
                showing: top,
                animated: false,
                prefixController: prefixController,
                hidesRootBar: hidesRootBar,
                updatesStatusBar: false
            )
        }
        updateHandoff()
    }

    func historySource(id: UUID) -> UIView? {
        guard reconciler.entries.isEmpty, let mine = tabRoot?.controller as? MinePageController else { return nil }
        return mine.historyZoomSource(id: id)
    }

    private func updateHandoff() {
        guard let entry = reconciler.entries.last, let request, let session,
              session.coordinator.shellSelection == request.selection,
              request.origin.count == controllers.count - 1,
              navigation?.topViewController === entry.controller,
              navigation?.viewIfLoaded?.window != nil else {
            handoffBinder.detach()
            return
        }
        handoffBinder.bind(destination: entry.destination, controller: entry.controller)
    }

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController, to toVC: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        reconciler.animationController(in: navigationController, operation: operation, from: fromVC, to: toVC)
    }

    func navigationController(_ navigationController: UINavigationController,
                              interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning)
        -> (any UIViewControllerInteractiveTransitioning)? {
        reconciler.interactionController(for: animationController)
    }

    func navigationController(_ nav: UINavigationController, willShow controller: UIViewController, animated: Bool) {
        guard nav === navigation else { return }
        reconciler.handleWillShow(
            controller,
            in: nav,
            animated: animated,
            prefixController: prefixController,
            currentToken: request,
            hidesRootBar: hidesRootBar,
            updatesStatusBar: false
        )
    }

    func navigationController(_ nav: UINavigationController, didShow controller: UIViewController, animated: Bool) {
        guard nav === navigation else { return }
        let expectedCount = controllers.count
        reconciler.handleDidShow(
            controller,
            in: nav,
            prefixController: prefixController,
            hidesRootBar: hidesRootBar,
            updatesStatusBar: false,
            detachRetiredInReverse: false,
            commitNativePop: { [weak self] origin, remainingCount in
                guard let self, let session = self.session else { return false }
                let path = Array(origin.origin.prefix(remainingCount - 1))
                guard origin.origin.count == expectedCount - 1,
                      session.applyShellReturn(path, request: origin) else { return false }
                // A second native pop can arrive before the next observed shell update.
                // Capture the committed path and its revision together.
                self.request = session.shellPathRequest(for: origin.selection, account: origin.account)
                return true
            },
            onSettled: { [weak self] in
                self?.updateHandoff()
            }
        )
    }

    func detach() {
        handoffBinder.detach()
        request = nil
        if let navigation {
            if navigation.delegate === self { navigation.delegate = nil }
            NativeShellPopGesture.detach(from: navigation)
        }
        navigation = nil
        session = nil
        reconciler.detachAll(inReverse: true)
        tabRoot?.detach()
        tabRoot = nil
        mineColumn = nil
    }
}

@MainActor
enum LegacyBarAppearance {
    /// Pre-iOS 26 tab bars default `scrollEdgeAppearance` to completely transparent
    /// whenever UIKit cannot auto-discover a root scroll view underneath them.
    /// Apply the standard translucent blur to both appearances on iOS 18.
    static func applyTabBar(_ tabBar: UITabBar) {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        if appearance.backgroundEffect == nil {
            appearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        }
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        tabBar.isTranslucent = true
    }

    static func applyNavigationBar(_ navigationBar: UINavigationBar) {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        if appearance.backgroundEffect == nil {
            appearance.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        }
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactAppearance = appearance
        navigationBar.compactScrollEdgeAppearance = appearance
        navigationBar.isTranslucent = true
    }
}

@MainActor
final class ShellTabSessions {
    @MainActor
    final class Stack {
        private final class StackNavigationController: UINavigationController {
            override func viewDidLoad() {
                super.viewDidLoad()
                view.backgroundColor = .systemBackground
                if #unavailable(iOS 26.0) {
                    LegacyBarAppearance.applyNavigationBar(navigationBar)
                }
            }

            override var childForStatusBarHidden: UIViewController? {
                NativeRouteChrome.isPlayerPage(topViewController) ? topViewController : super.childForStatusBarHidden
            }

            override var childForStatusBarStyle: UIViewController? {
                topViewController ?? super.childForStatusBarStyle
            }

            override var childForHomeIndicatorAutoHidden: UIViewController? {
                topViewController ?? super.childForHomeIndicatorAutoHidden
            }
        }

        let controller: UINavigationController = StackNavigationController()
        let driver = SidebarStackDriver()
        let history = MineHistorySession()
        let downloads = DownloadsRouteState()
    }
    private(set) var stacks: [SidebarSelection: Stack] = [:]
    weak var owner: ShellTabController?

    func stack(_ selection: SidebarSelection) -> Stack {
        if let stack = stacks[selection] { return stack }
        let stack = Stack()
        stacks[selection] = stack
        return stack
    }

    func retire(_ selection: SidebarSelection) {
        guard let stack = stacks.removeValue(forKey: selection) else { return }
        stack.history.cancelPending()
        stack.downloads.zoomSession.reset()
        stack.driver.detach()
    }
}

final class ShellTabController: UITabBarController, UITabBarControllerDelegate {
    func detailZoomSource(for route: Route) -> UIView? {
        guard let id = route.zoomSourceID, let sessions, sessions.owner === self,
              let stack = sessions.stacks.values.first(where: { $0.controller === selectedViewController })
        else { return nil }
        if let top = stack.controller.topViewController,
           let view = top.resolveZoomTransitionSource(for: id) {
            return view
        }
        return stack.driver.historySource(id: id)
    }

    override var childForStatusBarHidden: UIViewController? {
        selectedViewController ?? super.childForStatusBarHidden
    }

    override var childForStatusBarStyle: UIViewController? {
        selectedViewController ?? super.childForStatusBarStyle
    }

    override var childForHomeIndicatorAutoHidden: UIViewController? {
        selectedViewController ?? super.childForHomeIndicatorAutoHidden
    }

    private let accessory = NativeTabAccessoryDriver()
    private let profile = NativeSidebarProfile()
    private var sessions: ShellTabSessions?
    private var sidebarMode: Bool?
    private var synchronizing = false
    private var select: ((SidebarSelection) -> Void)?
    private var bindStack: ((SidebarSelection, ShellTabSessions.Stack) -> Void)?
    var onSelectionCommitted: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        delegate = self
        customizationIdentifier = "SwiftPili.root.tabs"
        if #unavailable(iOS 26.0) {
            LegacyBarAppearance.applyTabBar(tabBar)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if #unavailable(iOS 26.0) { accessory.layoutOverlay() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // A phone can switch from a bottom bar to a vertical bar without a change
        // to the tab catalog. Use the traits of this controller in this scene.
        if #available(iOS 26.0, *) {
            let minimize = ShellNavigationPolicy.minimizesTabs(
                idiom: traitCollection.userInterfaceIdiom,
                width: traitCollection.horizontalSizeClass,
                verticalBar: traitCollection.shellUsesVerticalBar
            )
            let behavior: UITabBarController.MinimizeBehavior = minimize ? .onScrollDown : .automatic
            if tabBarMinimizeBehavior != behavior { tabBarMinimizeBehavior = behavior }
        }
    }

    func update(session: AppSceneSession, account: UInt64, showsSidebar: Bool, sessions: ShellTabSessions,
                environment: AppServiceEnvironment, motion: AppMotionPreferences, bottom: CGFloat) {
        loadViewIfNeeded()
        synchronizing = true
        defer { synchronizing = false }
        let revision = session.detailPresentation.shellRevision
        if sessions.owner !== self {
            sessions.owner?.detach()
            sessions.owner = self
        }
        self.sessions = sessions
        select = { [weak session] selection in
            session?.selectShell(selection, account: account, sidebar: showsSidebar, shellRevision: revision)
        }
        bindStack = { [weak session] selection, stack in
            guard let session else { return }
            let request = session.shellPathRequest(for: selection, account: account)
            let path = showsSidebar ? NavigationProjection.contentStack(from: request.origin)
                                    : request.origin
            let nav = stack.controller
            switch selection {
            case .row(let row):
                stack.driver.bind(nav, session: session, row: row, request: request, path: path,
                                  environment: environment, motion: motion, bottom: bottom, downloads: stack.downloads)
            case .tab(let tab):
                stack.driver.bind(nav, session: session, tab: tab, history: stack.history, request: request,
                                  path: path, environment: environment, motion: motion, bottom: bottom,
                                  downloads: stack.downloads)
            }
        }
        if sidebarMode != showsSidebar {
            sidebarMode = showsSidebar
            mode = showsSidebar ? .tabSidebar : .tabBar
            if !showsSidebar { profile.detach() }
            let items = NativeTabCatalog.make(sidebar: showsSidebar) { [weak self] selection in
                guard let self, let sessions = self.sessions else { return UIViewController() }
                let stack = sessions.stack(selection)
                stack.controller.view.backgroundColor = .systemBackground
                self.bindStack?(selection, stack)
                return stack.controller
            }
            setTabs(items, animated: false)
            if #unavailable(iOS 26.0) {
                LegacyBarAppearance.applyTabBar(tabBar)
            }
            if !showsSidebar {
                for key in Array(sessions.stacks.keys) {
                    if case .row = key { sessions.retire(key) }
                }
            }
        }
        if showsSidebar {
            profile.update(on: self) { [weak self] in
                self?.select?(.tab(.mine))
                self?.onSelectionCommitted?()
            }
        }
        let selection = session.coordinator.shellSelection
        if let target = NativeTabCatalog.tab(for: selection, in: tabs), target !== selectedTab {
            selectedTab = target
        }
        for (key, stack) in sessions.stacks { bindStack?(key, stack) }
        accessory.update(on: self, session: session, account: account, motion: motion)
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        guard !synchronizing, tabBarController === self, let key = NativeTabCatalog.selection(for: tab),
              NativeTabCatalog.tab(for: key, in: tabs) === tab else { return }
        select?(key)
        onSelectionCommitted?()
    }

    func detach() {
        delegate = nil
        select = nil
        bindStack = nil
        onSelectionCommitted = nil
        accessory.detach()
        profile.detach()
        if let sessions, sessions.owner === self {
            for selection in Array(sessions.stacks.keys) { sessions.retire(selection) }
            sessions.owner = nil
        }
        sessions = nil
    }
}

/// A pop reveals the previous page without a dimming layer or opacity animation.
/// UIKit still owns the navigation bar, gesture admission and stack callbacks.
@MainActor
final class ShellPopAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private weak var pan: UIPanGestureRecognizer?
    private var interaction: UIPercentDrivenInteractiveTransition?

    static func make(in navigation: UINavigationController, operation: UINavigationController.Operation,
                     from: UIViewController, to: UIViewController) -> ShellPopAnimator? {
        guard operation == .pop, from.preferredTransition == nil, to.preferredTransition == nil,
              !AppMotionPreferences.current.reducesGeometry else { return nil }
        var gestures = [navigation.interactivePopGestureRecognizer]
        if #available(iOS 26.0, *) { gestures.append(navigation.interactiveContentPopGestureRecognizer) }
        let active = gestures.compactMap { $0 }.first { $0.state == .began || $0.state == .changed }
        let animator = ShellPopAnimator()
        if let active {
            guard let pan = active as? UIPanGestureRecognizer else { return nil }
            animator.pan = pan
        }
        return animator
    }

    func interactionController() -> UIPercentDrivenInteractiveTransition? {
        guard let pan else { return nil }
        if let interaction { return interaction }
        let driver = UIPercentDrivenInteractiveTransition()
        driver.completionCurve = .easeOut
        interaction = driver
        pan.addTarget(self, action: #selector(track(_:)))
        if pan.state == .ended || pan.state == .cancelled || pan.state == .failed {
            Task { @MainActor [weak self, weak pan] in
                guard let self, let pan else { return }
                self.track(pan)
            }
        }
        return driver
    }

    @objc private func track(_ sender: UIPanGestureRecognizer) {
        guard let interaction, let view = sender.view else { return }
        let sign: CGFloat = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        let progress = min(1, max(0, sign * sender.translation(in: view).x / max(1, view.bounds.width)))
        switch sender.state {
        case .changed:
            interaction.update(progress)
        case .ended:
            let velocity = sign * sender.velocity(in: view).x
            let finish = velocity > 650 || (velocity > -350 && progress >= 0.4)
            if finish { interaction.finish() } else { interaction.cancel() }
        case .cancelled, .failed:
            interaction.cancel()
        default: break
        }
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        0.32
    }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        guard let outgoing = context.view(forKey: .from), let incoming = context.view(forKey: .to),
              let destination = context.viewController(forKey: .to) else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        let frame = context.finalFrame(for: destination)
        let bounds = frame.isEmpty ? container.bounds : frame
        let distance = container.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -bounds.width : bounds.width
        let start = outgoing.center
        let end = CGPoint(x: bounds.midX, y: bounds.midY)
        UIView.performWithoutAnimation {
            incoming.isHidden = false
            incoming.alpha = 1
            incoming.transform = .identity
            incoming.frame = bounds
            container.insertSubview(incoming, belowSubview: outgoing)
            incoming.layoutIfNeeded()
            incoming.center.x = end.x - distance * 0.25
        }
        let curve: UIView.AnimationOptions = context.isInteractive ? .curveLinear : .curveEaseInOut
        UIView.animate(withDuration: transitionDuration(using: context), delay: 0, options: curve) {
            incoming.center = end
            outgoing.center.x = start.x + distance
        } completion: { _ in
            let completed = !context.transitionWasCancelled
            if !completed {
                incoming.removeFromSuperview()
                outgoing.center = start
            } else {
                incoming.center = end
            }
            context.completeTransition(completed)
        }
    }

    func animationEnded(_ transitionCompleted: Bool) {
        pan?.removeTarget(self, action: #selector(track(_:)))
        interaction = nil
    }
}
