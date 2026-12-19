import SwiftUI
import UIKit

private extension AppSceneSession.DetailCover {
    var isCurrentPresentation: Bool {
        let input = request.input
        return presented.wrappedValue && cycle == session.detailPresentation.coverCycle
            && request.generation == session.detailPresentation.generation
            && session.acceptsShellUpdate(account: input.accountRevision)
            && input == session.detailInput(account: input.accountRevision, sidebar: input.isEligible)
    }
}

final class DetailCoverAnchor: UIView, UIAdaptivePresentationControllerDelegate {
    // A page sheet can remain open indefinitely without a transition coordinator.
    // Follow its actual removal without taking over its presentation delegate.
    private final class DismissalProbe: UIView {
        var onRemoval: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { onRemoval?() }
        }
    }

    private var desired: DetailCoverStack?
    private var environment = AppServiceEnvironment()
    private var animated = false
    private var active: DetailCoverNavigationController?
    private var origin: AppSceneSession.DetailCover?
    private var identity: DetailCoverStack.Identity?
    private var interactiveOrigin: AppSceneSession.DetailCover?
    private var moving = false
    private var scheduled = false
    private var retry: Task<Void, Never>?
    private var retryAttempts = 0
    private var dismissalProbe: DismissalProbe?
    var blocksRootInteraction: Bool { active != nil }
    var onPresentationStateChanged: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopWaiting()
            return
        }
        schedule()
    }

    private func stopWaiting() {
        retry?.cancel()
        retry = nil
        retryAttempts = 0
        dismissalProbe?.onRemoval = nil
        dismissalProbe?.removeFromSuperview()
        dismissalProbe = nil
    }

    func update(_ stack: DetailCoverStack?, environment: AppServiceEnvironment, animated: Bool) {
        desired = stack
        self.environment = environment
        self.animated = animated
        if stack == nil { stopWaiting() }
        schedule()
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor in
            scheduled = false
            reconcile()
        }
    }

    private func shell(in controller: UIViewController) -> ShellTabController? {
        if let tabs = controller as? ShellTabController { return tabs }
        for child in controller.children {
            if let tabs = shell(in: child) { return tabs }
        }
        return nil
    }

    private func reconcile() {
        guard !moving else { return }
        if let active {
            if let stack = desired, origin?.cycle == stack.cover.cycle,
               identity == stack.identity, origin?.session === stack.cover.session {
                guard stack.cover.isCurrentPresentation else { return }
                origin = stack.cover
                active.bind(stack, environment: environment, animated: animated)
                return
            }
            if let transition = active.transitionCoordinator,
               transition.animate(alongsideTransition: nil, completion: { _ in self.schedule() }) { return }
            moving = true
            // Dismiss from the presenter so any page-owned sheet leaves with the stack.
            guard let presenter = active.presentingViewController else { finish(active); return }
            presenter.dismiss(animated: animated && !active.view.isHidden) { self.finish(active) }
            return
        }
        guard let stack = desired, stack.cover.isCurrentPresentation,
              let root = window?.rootViewController, let route = stack.path.first?.route else { return }
        if let other = root.presentedViewController {
            var top = other
            while let next = top.presentedViewController { top = next }
            if top.transitionCoordinator?.animate(alongsideTransition: nil, completion: { [weak self] _ in
                self?.schedule()
            }) == true { return }
            if let surface = top.viewIfLoaded, surface.window != nil {
                guard dismissalProbe?.superview !== surface else { return }
                stopWaiting()
                let probe = DismissalProbe(frame: .zero)
                probe.isUserInteractionEnabled = false
                probe.accessibilityElementsHidden = true
                probe.onRemoval = { [weak self] in self?.schedule() }
                dismissalProbe = probe
                surface.addSubview(probe)
            } else if retry == nil, UIApplication.shared.applicationState == .active {
                // UIKit may have already removed the modal's view while its presenter
                // still reports it. Back off only for that short handoff.
                let attempt = retryAttempts
                retryAttempts = min(attempt + 1, 4)
                let delayMs = 100 << attempt
                retry = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    self?.retry = nil
                    self?.schedule()
                }
            }
            return
        }
        stopWaiting()
        let navigation = DetailCoverNavigationController()
        let usesZoom = DetailTransitionStyle.current.allowsZoom(stack.motion)
            && shell(in: root)?.detailZoomSource(for: route) != nil
        // Always present the detail cover as `.fullScreen`. Using `.overFullScreen`
        // keeps the underlying tab shell mounted and causes nested `.overFullScreen`
        // rotation bugs (half-screen black) when PlayerFullscreenHostController rotates
        // to landscape, as well as top safe-area/status-bar misalignment on entry.
        navigation.modalPresentationStyle = .fullScreen
        navigation.modalPresentationCapturesStatusBarAppearance = true
        navigation.bind(stack, environment: environment, animated: false)
        guard navigation.topViewController != nil else { navigation.detach(); return }
        if usesZoom, let tabs = shell(in: root) {
            navigation.preferredTransition = PlayerZoomTransition.make(for: navigation) { [weak tabs] in
                tabs?.detailZoomSource(for: route)
            }
        }
        active = navigation
        identity = stack.identity
        origin = stack.cover
        moving = true
        onPresentationStateChanged?()
        navigation.presentationController?.delegate = self
        root.present(navigation, animated: animated) {
            self.moving = false
            self.schedule()
        }
    }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        guard let active, presentationController.presentedViewController === active,
              let origin, origin.isCurrentPresentation, let root = origin.root else { return false }
        let edge = origin.edgePop(for: root)
        return !active.isModalInPresentation && edge.isAtRoot && !edge.isBlocked()
    }

    func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        guard let active, presentationController.presentedViewController === active else { return }
        interactiveOrigin = origin
        active.transitionCoordinator?.notifyWhenInteractionChanges { [weak self] context in
            if context.isCancelled { self?.interactiveOrigin = nil }
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let active, presentationController.presentedViewController === active else { return }
        let request = interactiveOrigin ?? origin
        request?.presented.wrappedValue = false
        origin = request
        finish(active)
    }

    private func finish(_ navigation: DetailCoverNavigationController) {
        guard active === navigation else { return }
        navigation.detach()
        active = nil
        interactiveOrigin = nil
        moving = false
        onPresentationStateChanged?()
        origin?.dismissed()
        origin = nil
        schedule()
    }
}

final class DetailCoverNavigationController: UINavigationController, UINavigationControllerDelegate {
    @MainActor
    private struct Entry {
        let occurrence: DetailRouteOccurrence
        let destination: NativeRouteDestination
        let page: NativeRoutePage

        var controller: UIViewController { page.controller }
        var hidesBar: Bool { NativeRouteChrome.isPlayer(occurrence.route) }
    }

    private var entries: [Entry] = []
    private var cover: AppSceneSession.DetailCover?
    private var returning: AppSceneSession.DetailCover?
    private var deferred: (() -> Void)?
    private var applying = false
    private let edge = DetailCoverEdgePopHost.Coordinator()
    private var pendingMount: Task<Void, Never>?
    private let closeItem = DetailRootCloseItem()
    private let handoff = NativeShellHandoff()
    private var observation = 0
    private var lastDownloadSource: UUID?

    private let overlay = ShellOverlayController()
    private let gate = PresentationDismissGestureGate.ProbeView()
    private var hidesStatus = false
    override var prefersStatusBarHidden: Bool { hidesStatus }
    override var childForStatusBarHidden: UIViewController? { hidesStatus ? nil : topViewController }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if overlay.viewIfLoaded?.superview === view { view.bringSubviewToFront(overlay.view) }
    }

    override var childForStatusBarStyle: UIViewController? { topViewController }
    override var childForHomeIndicatorAutoHidden: UIViewController? { topViewController }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        addChild(overlay)
        overlay.view.frame = view.bounds
        overlay.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(overlay.view)
        overlay.didMove(toParent: self)
        gate.isUserInteractionEnabled = false
        view.addSubview(gate)
        delegate = self
        NativeShellPopGesture.attach(to: self)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        mountEdge()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateVisiblePage()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        observation &+= 1
        pendingMount?.cancel()
        handoff.detach()
        edge.detach()
    }

    func bind(_ stack: DetailCoverStack, environment: AppServiceEnvironment, animated: Bool) {
        let cover = stack.cover
        let session = cover.session
        // Keep the outgoing pages intact while the outer cover is dismissing.
        guard let root = stack.path.first, cover.root == root, cover.isCurrentPresentation,
              cover.request.input.navigation?.path == stack.path else { return }

        loadViewIfNeeded()
        if returning != nil || (!entries.isEmpty && transitionCoordinator != nil) {
            deferred = { [weak self] in self?.bind(stack, environment: environment, animated: animated) }
            // didShow settles native returns, including cancelled gestures.
            if returning != nil { return }
            if transitionCoordinator?.animate(alongsideTransition: nil, completion: { [weak self] _ in
                Task { @MainActor in self?.flushDeferred() }
            }) == true { return }
        }
        deferred = nil
        let common = zip(entries, stack.path).prefix { $0.0.occurrence == $0.1 }.count
        // Resolve the whole suffix before altering the live stack. Skipping a route
        // would shift every subsequent player position and invalidate native pops.
        var additions: [NativeRouteDestination] = []
        for occurrence in stack.path.dropFirst(common) {
            guard let destination = NativeRouteDestination.stackPage(
                occurrence.route, parent: environment.contentLinkContext, position: occurrence.position
            ) else { return }
            additions.append(destination)
        }
        hidesStatus = stack.hidesStatus
        isModalInPresentation = stack.path.count > 1 || stack.ownsTouch
        gate.setHeld(stack.guardsContent, policy: .videoDetailBrowsing)
        stack.overlay.bind(overlay, environment: environment)
        self.cover = cover
        let retired = Array(entries.dropFirst(common))
        entries.removeLast(retired.count)
        for (index, occurrence) in stack.path.enumerated() {
            let destination = index < common ? entries[index].destination : additions[index - common]
            var input = NativeRouteInput(destination: destination, coordinator: session.coordinator,
                                         environment: environment, motion: stack.motion, bottomInset: 0,
                                         scrollTick: stack.scrollTick, covers: stack.covers)
            if index == stack.path.count - 1 {
                input.liveFlags = stack.live
                input.bangumiFlags = stack.bangumi
            }
            let page = index < common ? entries[index].page : input.makePage(after: entries.last?.page)
            let controller = page.controller
            input.nativeDismiss = { [weak self, weak controller] in
                guard let self, let controller, self.topViewController === controller,
                      self.entries.last?.occurrence == occurrence else { return }
                self.dismissPage(occurrence, from: cover)
            }
            if index >= common {
                configure(controller, route: occurrence.route, motion: stack.motion)
                entries.append(Entry(occurrence: occurrence, destination: destination, page: page))
            }
            page.apply(input, initial: index >= common)
            if index >= common { controller.didFinishHostUpdate() }
        }

        if !additions.isEmpty || !retired.isEmpty {
            let animate = animated && !stack.motion.reducesGeometry && common > 0 && view.window != nil
            applyControllers(animated: animate)
            if !retired.isEmpty {
                let release: @MainActor () -> Void = { retired.reversed().forEach { $0.page.detach() } }
                if transitionCoordinator?.animate(alongsideTransition: nil, completion: { _ in release() }) != true {
                    release()
                }
            }
        }
        var gesture = cover.edgePop(for: root)
        let blocked = gesture.isBlocked
        gesture.isBlocked = { [weak self, live = stack.live, bangumi = stack.bangumi] in
            guard let self, self.viewControllers.count == 1, self.transitionCoordinator == nil,
                  self.topViewController?.isModalInPresentation != true else { return true }
            return blocked() || live?.ownsTouch == true || bangumi?.ownsTouch == true
        }
        edge.host = gesture
        mountEdge()
        updateVisiblePage()
    }

    private func dismissPage(_ occurrence: DetailRouteOccurrence, from origin: AppSceneSession.DetailCover) {
        let request = origin.request
        let session = origin.session
        guard transitionCoordinator == nil, cover?.cycle == origin.cycle,
              let navigation = request.input.navigation, navigation.path.last == occurrence else { return }
        if occurrence != navigation.root {
            let pushed = Array(navigation.path.dropFirst().dropLast())
            session.returnDetail(.stack(navigation.root, pushed), request: request)
        } else if let close = origin.closeAction(for: occurrence) {
            close()
        } else if session.acceptsShellUpdate(account: request.input.accountRevision) {
            // Player and web controls request an animated exit. Only a completed
            // modal dismissal or root edge drag may suppress the exit animation.
            let current = session.detailInput(account: request.input.accountRevision, sidebar: request.input.isEligible)
            session.detailPresentation.pop(request, to: [], current: current, coordinator: session.coordinator)
        }
    }

    private func configure(_ controller: UIViewController, route: Route, motion: AppMotionPreferences) {
        controller.navigationItem.largeTitleDisplayMode = .never
        if let title = NativeRouteChrome.title(for: route) { controller.title = title }
        if DetailTransitionStyle.current.allowsZoom(motion), let id = route.zoomSourceID,
           let source = entries.last?.controller,
           source.resolveZoomTransitionSource(for: id) != nil {
            controller.preferredTransition = PlayerZoomTransition.make(for: controller) { [weak source] in
                source?.resolveZoomTransitionSource(for: id)
            }
        }
    }

    private func mountEdge() {
        pendingMount?.cancel()
        guard edge.host != nil, viewIfLoaded?.window != nil else { return }
        edge.attachIfNeeded(to: self)
        pendingMount = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self, viewIfLoaded?.window != nil else { return }
            edge.host?.onMounted?()
        }
    }

    private func applyControllers(animated: Bool) {
        applying = true
        defer { applying = false }
        setViewControllers(entries.map { $0.controller }, animated: animated)
    }

    private func flushDeferred() {
        let update = deferred
        deferred = nil
        update?()
    }

    private func updateBar(for controller: UIViewController, animated: Bool) {
        guard let entry = entries.first(where: { $0.controller === controller }) else { return }
        if isNavigationBarHidden != entry.hidesBar {
            setNavigationBarHidden(entry.hidesBar, animated: animated)
        }
        setNeedsStatusBarAppearanceUpdate()
    }

    private func updateVisiblePage() {
        observation &+= 1
        guard let top = entries.last, topViewController === top.controller, let cover else { return }
        updateBar(for: top.controller, animated: false)
        closeItem.update(owner: top.controller, action: cover.closeAction(for: top.occurrence))
        guard viewIfLoaded?.window != nil else { return }
        let target: HandoffTarget? = withObservationTracking {
            switch top.destination {
            case .userSpace(_, let state):
                top.controller.navigationItem.title = state.title
                return state.handoff
            case .article(let id, let state):
                top.controller.navigationItem.title = state.navigationTitle
                return state.handoff(cvid: id)
            case .downloads(let state):
                if let id = state.zoomSession.source?.id, id != lastDownloadSource {
                    lastDownloadSource = id
                    Task { @MainActor [weak self, weak controller = top.controller] in
                        guard let self, let controller, self.topViewController === controller,
                              controller.viewIfLoaded?.window != nil, self.returning == nil,
                              self.cover?.cycle == cover.cycle, cover.isCurrentPresentation else { return }
                        state.completeZoom(id)
                    }
                }
                return nil
            default: return nil
            }
        } onChange: { [weak self, observation] in
            Task { @MainActor in
                guard let self, self.observation == observation else { return }
                self.updateVisiblePage()
            }
        }
        handoff.update(target, on: top.controller)
    }

    func navigationController(_ navigationController: UINavigationController,
                              animationControllerFor operation: UINavigationController.Operation,
                              from fromVC: UIViewController, to toVC: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        ShellPopAnimator.make(in: navigationController, operation: operation, from: fromVC, to: toVC)
    }

    func navigationController(_ navigationController: UINavigationController,
                              interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning)
        -> (any UIViewControllerInteractiveTransitioning)? {
        (animationController as? ShellPopAnimator)?.interactionController()
    }

    func navigationController(_ navigationController: UINavigationController, willShow controller: UIViewController,
                              animated: Bool) {
        updateBar(for: controller, animated: animated)
        guard !applying, controller !== entries.last?.controller else { return }
        returning = cover
        transitionCoordinator?.notifyWhenInteractionChanges { [weak self] context in
            guard context.isCancelled, let from = context.viewController(forKey: .from) else { return }
            self?.updateBar(for: from, animated: context.isAnimated)
        }
    }

    func navigationController(_ navigationController: UINavigationController, didShow controller: UIViewController,
                              animated: Bool) {
        guard !applying, controller === topViewController else { return }
        defer {
            returning = nil
            updateVisiblePage()
            if deferred != nil { Task { @MainActor [weak self] in self?.flushDeferred() } }
        }
        let count = viewControllers.count
        guard let origin = returning, count > 0, count < entries.count, let root = entries.first?.occurrence else { return }
        let remaining = entries.prefix(count)
        let pushed = remaining.dropFirst().map { $0.occurrence }
        if viewControllers.elementsEqual(remaining, by: { $0 === $1.controller }),
           origin.session.returnDetail(.stack(root, pushed), request: origin.request) {
            deferred = nil
            let retired = Array(entries.dropFirst(count))
            entries.removeLast(retired.count)
            retired.reversed().forEach { $0.page.detach() }
        } else {
            // A newer coordinator change won the race with the gesture.
            applyControllers(animated: false)
        }
    }

    func detach() {
        observation &+= 1
        pendingMount?.cancel()
        pendingMount = nil
        delegate = nil
        NativeShellPopGesture.detach(from: self)
        edge.detach()
        edge.host = nil
        gate.setHeld(false, policy: .videoDetailBrowsing)
        overlay.detach()
        overlay.willMove(toParent: nil)
        overlay.view.removeFromSuperview()
        overlay.removeFromParent()
        closeItem.detach()
        handoff.detach()
        deferred = nil
        returning = nil
        cover = nil
        entries.reversed().forEach { $0.page.detach() }
        entries.removeAll()
    }
}

@MainActor
struct DetailCoverEdgePopHost {
    let isAtRoot: Bool
    var onMounted: (@MainActor () -> Void)?
    var isBlocked: @MainActor () -> Bool = { false }
    let onPop: @MainActor () -> Bool

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private static let popTranslationThreshold: CGFloat = 56
        private static let popVelocityThreshold: CGFloat = 420

        var host: DetailCoverEdgePopHost? {
            didSet { recognizer.isEnabled = isAtRoot }
        }
        private var isAtRoot: Bool { host?.isAtRoot == true }
        private func isBlocked() -> Bool { host?.isBlocked() ?? true }
        private var pendingPop: (@MainActor () -> Bool)?
        private var savedTransform: CGAffineTransform?
        private var savedShadowColor: CGColor?

        private let recognizer = UIScreenEdgePanGestureRecognizer()
        private weak var attachedView: UIView?
        private weak var coverController: UIViewController?
        private var isDragging = false
        private var isFinishingPop = false
        private var savedShadowOpacity: Float = 0
        private var savedShadowRadius: CGFloat = 0
        private var savedShadowOffset: CGSize = .zero
        private var savedShadowPath: CGPath?

        override init() {
            super.init()
            recognizer.edges = .left
            recognizer.isEnabled = isAtRoot
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(handleEdgePan(_:)))
        }

        func attachIfNeeded(to navigation: UINavigationController) {
            // Move the modal surface, including the mini player and notice overlay.
            var controller: UIViewController = navigation
            while let parent = controller.parent { controller = parent }
            guard let targetView = controller.viewIfLoaded, targetView.window != nil else {
                detach()
                return
            }
            let isRTL = targetView.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let leadingEdge: UIRectEdge = isRTL ? .right : .left
            if recognizer.edges != leadingEdge {
                recognizer.edges = leadingEdge
            }
            recognizer.isEnabled = isAtRoot
            if attachedView !== targetView {
                detach()
                targetView.addGestureRecognizer(recognizer)
                attachedView = targetView
                coverController = controller
            }
        }

        func detach() {
            if let view = attachedView {
                restoreVisualState(on: view)
                view.removeGestureRecognizer(recognizer)
            }
            attachedView = nil
            coverController = nil
            pendingPop = nil
            isDragging = false
            isFinishingPop = false
        }

        @objc private func handleEdgePan(_ sender: UIScreenEdgePanGestureRecognizer) {
            guard !isFinishingPop, let targetView = sender.view else { return }
            guard isAtRoot, !isBlocked() else {
                cancelDrag(on: targetView, animated: false)
                return
            }
            let isRTL = targetView.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let rawTranslation = sender.translation(in: targetView.superview ?? targetView).x
            let rawVelocity = sender.velocity(in: targetView.superview ?? targetView).x
            let translation = isRTL ? -rawTranslation : rawTranslation
            let velocity = isRTL ? -rawVelocity : rawVelocity

            switch sender.state {
            case .began:
                beginDrag(on: targetView)
            case .changed:
                guard isDragging else { return }
                let clamped = max(0, translation)
                let signedX = isRTL ? -clamped : clamped
                targetView.transform = (savedTransform ?? .identity).translatedBy(x: signedX, y: 0)
            case .ended:
                guard isDragging else { return }
                let width = max(targetView.bounds.width, 320)
                let shouldPop = translation > max(Self.popTranslationThreshold, width * 0.22)
                    || velocity > Self.popVelocityThreshold
                if shouldPop {
                    finishHorizontalPop(
                        on: targetView,
                        width: width,
                        clampedTranslation: max(0, translation),
                        velocity: velocity,
                        isRTL: isRTL
                    )
                } else {
                    cancelDrag(on: targetView, animated: true)
                }
            case .cancelled, .failed:
                cancelDrag(on: targetView, animated: true)
            default:
                break
            }
        }

        private func beginDrag(on view: UIView) {
            isDragging = true
            pendingPop = host?.onPop
            guard savedTransform == nil else { return }
            savedTransform = view.transform
            savedShadowColor = view.layer.shadowColor
            savedShadowOpacity = view.layer.shadowOpacity
            savedShadowRadius = view.layer.shadowRadius
            savedShadowOffset = view.layer.shadowOffset
            savedShadowPath = view.layer.shadowPath
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.22
            view.layer.shadowRadius = 18
            view.layer.shadowOffset = CGSize(width: -4, height: 0)
            view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
        }

        private func finishHorizontalPop(
            on view: UIView,
            width: CGFloat,
            clampedTranslation: CGFloat,
            velocity: CGFloat,
            isRTL: Bool
        ) {
            isDragging = false
            isFinishingPop = true
            let exitX = isRTL ? -width : width
            let complete: @MainActor (Bool) -> Void = { [weak self, weak view] finished in
                guard let self, let view, self.attachedView === view, self.isFinishingPop else { return }
                defer { self.isFinishingPop = false; self.pendingPop = nil }
                guard finished, self.isAtRoot, !self.isBlocked(),
                      self.coverController?.presentedViewController == nil, let pop = self.pendingPop else {
                    self.restoreVisualState(on: view)
                    return
                }
                view.isHidden = true
                var transaction = Transaction()
                transaction.disablesAnimations = true
                if !withTransaction(transaction, pop) {
                    self.restoreVisualState(on: view)
                }
            }
            if UIAccessibility.isReduceMotionEnabled {
                view.transform = CGAffineTransform(translationX: exitX, y: 0)
                complete(true)
                return
            }
            let remaining = max(0, width - clampedTranslation)
            let baseDuration: TimeInterval = 0.22
            let velocityDuration = velocity > 0 ? TimeInterval(remaining / velocity) : baseDuration
            let distanceDuration = baseDuration * TimeInterval(remaining / max(width, 1)) + 0.04
            let duration = max(0.08, min(baseDuration, min(velocityDuration, distanceDuration)))
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                view.transform = CGAffineTransform(translationX: exitX, y: 0)
            } completion: { finished in
                MainActor.assumeIsolated { complete(finished) }
            }
        }

        private func cancelDrag(on view: UIView, animated: Bool) {
            guard let savedTransform else { return }
            isDragging = false
            pendingPop = nil
            guard animated, !UIAccessibility.isReduceMotionEnabled else {
                restoreVisualState(on: view)
                return
            }
            UIView.animate(
                springDuration: 0.28,
                bounce: 0.04,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                view.transform = savedTransform
            } completion: { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, let view, !self.isDragging, !self.isFinishingPop else { return }
                    self.restoreVisualState(on: view)
                }
            }
        }

        private func restoreVisualState(on view: UIView) {
            guard let savedTransform else { return }
            view.transform = savedTransform
            self.savedTransform = nil
            view.isHidden = false
            view.layer.shadowColor = savedShadowColor
            view.layer.shadowOpacity = savedShadowOpacity
            view.layer.shadowRadius = savedShadowRadius
            view.layer.shadowOffset = savedShadowOffset
            view.layer.shadowPath = savedShadowPath
            savedShadowPath = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isAtRoot, !isFinishingPop, !isBlocked(),
                  coverController?.preferredTransition == nil,
                  coverController?.presentedViewController == nil,
                  let edgePan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else {
                return false
            }
            let velocity = edgePan.velocity(in: edgePan.view)
            let isRTL = edgePan.view?.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let inwardVelocity = isRTL ? -velocity.x : velocity.x
            return inwardVelocity >= 0 && abs(velocity.x) >= abs(velocity.y) * 0.75
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard isAtRoot, !isBlocked(),
                  coverController?.preferredTransition == nil,
                  coverController?.presentedViewController == nil,
                  otherGestureRecognizer !== gestureRecognizer else {
                return false
            }
            return !(otherGestureRecognizer is UITapGestureRecognizer)
        }
    }
}
