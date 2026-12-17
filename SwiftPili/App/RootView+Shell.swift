import SwiftData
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

/// The sidebar owns a content-only stack. Player and detail routes are
/// presented by the scene's independent cover and must never be pushed here.
@MainActor
final class SidebarStackDriver: NSObject, UINavigationControllerDelegate {
    private struct Entry {
        let route: Route
        let destination: NativeRouteDestination
        let page: NativeRoutePage
    }

    private var entries: [Entry] = []
    private var tabRoot: ShellRootPage?
    private var mineColumn: WideMineColumn?
    private var controllers: [UIViewController] {
        var result: [UIViewController] = []
        if let mineColumn { result.append(mineColumn) }
        else if let tabRoot { result.append(tabRoot.controller) }
        result.append(contentsOf: entries.map { $0.page.controller as UIViewController })
        return result
    }
    private weak var session: AppSceneSession?
    private weak var navigation: UINavigationController?
    private var request: AppSceneSession.ShellPathRequest?
    private var returning: AppSceneSession.ShellPathRequest?
    private var deferred: (() -> Void)?
    private var applying = false
    private var hidesRootBar = false
    private let handoff = NativeShellHandoff()
    private var observation = 0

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
        let input = ShellRootInput(coordinator: session.coordinator, environment: environment, history: history,
                                   motion: motion, bottomInset: bottom, tab: tab,
                                   selected: session.coordinator.shellSelection == request.selection,
                                   scrollTick: session.coordinator.scrollToTopTick)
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
        if !nav.viewControllers.isEmpty, let transition = nav.transitionCoordinator {
            deferred = { [weak self, weak nav, weak session] in
                guard let self, let nav, let session else { return }
                self.sync(nav, session: session, root: root, request: request, routes: routes,
                          environment: environment, motion: motion, bottom: bottom, downloads: downloads)
            }
            let scheduled = transition.animate(alongsideTransition: nil) { [weak self] _ in
                Task { @MainActor in self?.flushDeferred() }
            }
            if scheduled { return }
        }
        self.session = session
        self.request = request
        deferred = nil
        let newRoot = root != nil && tabRoot == nil
        // Only a regular-width iPad needs a root bar for sidebar controls.
        hidesRootBar = root != nil && !ShellNavigationPolicy.showsSidebar(
            isPad: DeviceCapability.supportsSidebarNavigation,
            isRegularWidth: environment.horizontalSizeClass == .regular
        )
        if let root {
            let page = tabRoot ?? root.makePage()
            tabRoot = page
            if newRoot {
                page.controller.navigationItem.largeTitleDisplayMode = .never
                if root.tab == .mine {
                    mineColumn = WideMineColumn(page: page.controller)
                    mineColumn?.loadViewIfNeeded()
                } else {
                    page.controller.title = NSLocalizedString(root.tab.titleKey, comment: "")
                }
            }
            page.apply(root)
        }
        let occurrences: [DetailRouteOccurrence]
        if case .tab(let tab) = request.selection {
            occurrences = NavigationProjection.compactOccurrences(from: request.origin, tab: tab)
        } else {
            occurrences = []
        }
        let common = zip(entries, routes).prefix { $0.0.route == $0.1 }.count
        let retired = Array(entries.dropFirst(common))
        entries.removeLast(retired.count)
        for (index, route) in routes.enumerated() {
            let destination: NativeRouteDestination
            if index < common {
                destination = entries[index].destination
            } else if route == .downloads {
                destination = .downloads(downloads)
            } else {
                let position = occurrences.indices.contains(index) ? occurrences[index].position : nil
                guard let next = NativeRouteDestination.stackPage(route, parent: environment.contentLinkContext,
                                                                 position: position) else { continue }
                destination = next
            }
            var input = NativeRouteInput(destination: destination, coordinator: session.coordinator,
                                         environment: environment, motion: motion, bottomInset: bottom,
                                         scrollTick: session.coordinator.scrollToTopTick,
                                         covers: CoverPresentationStore.shared.presentation)
            let page = index < common ? entries[index].page : input.makePage(after: entries.last?.page)
            let controller = page.controller
            let depth = index + (tabRoot == nil ? 0 : 1)
            input.nativeDismiss = { [weak nav, weak controller, weak session] in
                guard let nav, let session, let controller, nav.topViewController === controller,
                      nav.viewIfLoaded?.window != nil, nav.presentedViewController == nil,
                      !nav.isBeingDismissed, !controller.isMovingFromParent,
                      depth > 0, depth == request.origin.count, nav.transitionCoordinator == nil else { return }
                _ = session.applyShellReturn(Array(request.origin.prefix(depth - 1)), request: request)
            }
            if index >= common {
                if case .offline = destination, !motion.reducesGeometry,
                   let id = route.zoomSourceID,
                   let source = entries.last?.page.controller as? DownloadsPageController,
                   source.nativeZoomSource(for: id) != nil {
                    controller.preferredTransition = .zoom { [weak source] _ in
                        source?.nativeZoomSource(for: id)
                    }
                }
                if !motion.reducesGeometry,
                   entries.isEmpty, let id = route.zoomSourceID,
                   let mine = tabRoot?.controller as? MinePageController,
                   mine.historyZoomSource(id: id) != nil {
                    controller.preferredTransition = .zoom { [weak mine] _ in
                        mine?.historyZoomSource(id: id)
                    }
                }
                entries.append(Entry(route: route, destination: destination, page: page))
                controller.navigationItem.largeTitleDisplayMode = .never
                switch route {
                case .search: controller.title = String(localized: "Search")
                case .messages: controller.title = String(localized: "Messages")
                case .downloads: controller.title = String(localized: "Downloads")
                case .musicInfo: controller.title = String(localized: "Music")
                case .chat(_, let name, _): controller.title = name
                case .momentDetail: controller.title = String(localized: "Moment")
                case .commentThread: controller.title = String(localized: "Thread")
                case .articleReader: controller.title = String(localized: "Article")
                default: break
                }
                switch route {
                case .momentDetail, .commentThread, .articleReader, .offlinePlayer, .offlinePager, .liveRoom,
                     .bangumiDetail, .bangumiHistory, .videoDetail:
                    controller.hidesBottomBarWhenPushed = true
                default: break
                }
            }
            page.apply(input, initial: index >= common)
            if index >= common { controller.didFinishHostUpdate() }
        }
        let changed = newRoot || common != routes.count || !retired.isEmpty
        if changed {
            applying = true
            let animate = nav.viewIfLoaded?.window != nil && nav.presentedViewController == nil
                && !nav.isBeingDismissed && !motion.reducesGeometry && !nav.viewControllers.isEmpty
            nav.setViewControllers(controllers, animated: animate)
            applying = false
            if let transition = nav.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { _ in retired.forEach { $0.page.detach() } }
            } else {
                retired.forEach { $0.page.detach() }
            }
        }
        if let top = nav.topViewController {
            updateNavigationBar(nav, showing: top, animated: false)
        }
        updateHandoff()
    }

    private func updateNavigationBar(_ nav: UINavigationController, showing controller: UIViewController, animated: Bool) {
        let hidden = controller is OfflinePlayerSessionController || controller is LiveRouteController
            || controller is BangumiRouteController || controller is VideoRouteController
            || (hidesRootBar && (controller === mineColumn || controller === tabRoot?.controller))
        if nav.isNavigationBarHidden != hidden { nav.setNavigationBarHidden(hidden, animated: animated) }
    }

    private func flushDeferred() {
        let update = deferred
        deferred = nil
        update?()
    }

    func historySource(id: UUID) -> UIView? {
        guard entries.isEmpty, let mine = tabRoot?.controller as? MinePageController else { return nil }
        return mine.historyZoomSource(id: id)
    }

    private func updateHandoff() {
        observation &+= 1
        guard let entry = entries.last, let request, let session,
              session.coordinator.shellSelection == request.selection,
              request.origin.count == controllers.count - 1,
              navigation?.topViewController === entry.page.controller,
              navigation?.viewIfLoaded?.window != nil else {
            handoff.detach()
            return
        }
        let target: HandoffTarget? = withObservationTracking {
            switch entry.destination {
            case .userSpace(_, let state):
                entry.page.controller.navigationItem.title = state.title
                return state.handoff
            case .article(let cvid, let state):
                entry.page.controller.navigationItem.title = state.navigationTitle
                return state.handoff(cvid: cvid)
            default: return nil
            }
        } onChange: { [weak self, observation] in
            Task { @MainActor in
                guard let self, self.observation == observation else { return }
                self.updateHandoff()
            }
        }
        handoff.update(target, on: entry.page.controller)
    }

    func navigationController(_ nav: UINavigationController, willShow controller: UIViewController, animated: Bool) {
        updateNavigationBar(nav, showing: controller, animated: animated)
        guard !applying, nav === navigation else { return }
        returning = nav.viewControllers.count < controllers.count ? request : nil
        nav.transitionCoordinator?.notifyWhenInteractionChanges { [weak self, weak nav] context in
            guard let self, let nav, nav === self.navigation, context.isCancelled,
                  let from = context.viewController(forKey: .from) else { return }
            self.returning = nil
            self.updateNavigationBar(nav, showing: from, animated: context.isAnimated)
        }
    }

    func navigationController(_ nav: UINavigationController, didShow controller: UIViewController, animated: Bool) {
        guard nav === navigation, !applying else { return }
        updateNavigationBar(nav, showing: controller, animated: false)
        defer { returning = nil; updateHandoff() }
        let count = nav.viewControllers.count
        guard let request = returning, count > 0, count < controllers.count,
              nav.viewControllers.elementsEqual(controllers.prefix(count), by: { $0 === $1 }),
              controller === nav.topViewController else { return }
        let path = Array(request.origin.prefix(count - 1))
        if request.origin.count == controllers.count - 1,
           session?.applyShellReturn(path, request: request) == true {
            deferred = nil
            let retired = Array(entries.dropFirst(count - (tabRoot == nil ? 0 : 1)))
            entries.removeLast(retired.count)
            retired.forEach { $0.page.detach() }
        } else {
            applying = true
            nav.setViewControllers(controllers, animated: false)
            applying = false
        }
    }

    func detach() {
        observation &+= 1
        handoff.detach()
        deferred = nil
        returning = nil
        request = nil
        if let navigation {
            if navigation.delegate === self { navigation.delegate = nil }
            NativeShellPopGesture.detach(from: navigation)
        }
        navigation = nil
        session = nil
        entries.reversed().forEach { $0.page.detach() }
        entries.removeAll()
        tabRoot?.detach()
        tabRoot = nil
        mineColumn = nil
    }
}

@MainActor
final class ShellTabSessions {
    @MainActor
    final class Stack {
        private final class StackNavigationController: UINavigationController {
            override var childForStatusBarHidden: UIViewController? {
                switch topViewController {
                case is LiveRouteController, is OfflinePlayerSessionController, is BangumiRouteController, is VideoRouteController: return topViewController
                default: return super.childForStatusBarHidden
                }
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
        if let downloads = stack.controller.topViewController as? DownloadsPageController {
            return downloads.nativeZoomSource(for: id)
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

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        delegate = self
        customizationIdentifier = "SwiftPili.root.tabs"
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
                stack.controller.view.backgroundColor = .clear
                self.bindStack?(selection, stack)
                return stack.controller
            }
            setTabs(items, animated: false)
            if !showsSidebar {
                for key in Array(sessions.stacks.keys) {
                    if case .row = key { sessions.retire(key) }
                }
            }
        }
        if showsSidebar {
            profile.update(on: self) { [weak self] in self?.select?(.tab(.mine)) }
        }
        let selection = session.coordinator.shellSelection
        if let target = NativeTabCatalog.tab(for: selection, in: tabs), target !== selectedTab {
            NativeTabCatalog.select(target, on: self)
        }
        for (key, stack) in sessions.stacks { bindStack?(key, stack) }
        accessory.update(on: self, session: session, account: account, motion: motion)
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) {
        guard !synchronizing, tabBarController === self, let key = NativeTabCatalog.selection(for: tab),
              NativeTabCatalog.tab(for: key, in: tabs) === tab else { return }
        select?(key)
    }

    func detach() {
        delegate = nil
        select = nil
        bindStack = nil
        accessory.detach()
        profile.detach()
        if let sessions, sessions.owner === self {
            for selection in Array(sessions.stacks.keys) { sessions.retire(selection) }
            sessions.owner = nil
        }
        sessions = nil
    }
}
