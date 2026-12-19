import Observation
import UIKit

@MainActor
@Observable
final class CommentThreadNavigationSession {
    private(set) var isActive = true
    @ObservationIgnored private var exitHandler: (() -> Void)?

    // Interactive cancellation must leave the session and its link requests intact.
    func setExitHandler(_ handler: @escaping () -> Void) {
        guard isActive else { return }
        exitHandler = handler
    }

    func end() {
        guard isActive else { return }
        isActive = false
        let handler = exitHandler
        exitHandler = nil
        handler?()
    }
}

@MainActor
struct CommentReplyRoot {
    let make: () -> CommentFeedPageController
    let update: (CommentFeedPageController, CommentFeedEnvironment) -> Void
    let linksCurrent: @MainActor @Sendable () -> Bool
    var openLink: ((URL, ContentLinkContext) -> Void)?

    init<Page: CommentFeedPageController>(make: @escaping () -> Page,
                                         linksCurrent: @escaping @MainActor @Sendable () -> Bool,
                                         update: @escaping (Page, CommentFeedEnvironment) -> Void) {
        self.make = make
        self.linksCurrent = linksCurrent
        self.update = { page, environment in
            guard let page = page as? Page else { return }
            update(page, environment)
        }
    }

    init(config: UIKitCommentFeedConfiguration, header: CommentSheetListHeader? = nil,
         composer: CommentFeedPageController.Composer? = nil, toast: ToastMessage? = nil,
         linksCurrent: @escaping @MainActor @Sendable () -> Bool) {
        let filtered = CommentFeedContext().filtered(config)
        self.init(make: { CommentFeedPageController() }, linksCurrent: linksCurrent) { page, environment in
            page.apply(config: filtered, environment: environment, header: header.map(CommentFeedPageController.Header.sheet),
                       locating: false, bottomInset: 0, composer: composer, toast: toast)
        }
    }
}

@MainActor
struct CommentReplyDestination {
    let target: CommentThreadTarget
    let header: CommentThreadHeader
    var upMid: Int?
    var retainedStore: CommentThreadStore?
    var onAvatarTap: ((Int) -> Void)?
    var onComposerExpansionChanged: ((Bool) -> Void)?
    var isCurrent: @MainActor @Sendable () -> Bool = { true }
    var openLink: ((URL, ContentLinkContext) -> Void)?
}

private typealias ReplyZoomContext = UIViewController.Transition.ZoomSourceViewProviderContext

extension CommentReplyStack {
    @MainActor
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIGestureRecognizerDelegate,
        CommentZoomDismissalHost {
        private weak var navigation: UINavigationController?
        private weak var intent: CommentZoomPresentation?
        private var root: CommentFeedPageController?
        private var destination: CommentThreadPageController?
        private var destinationContent: CommentReplyDestination?
        private var environment = CommentFeedEnvironment()
        private var parentLink: ContentLinkContext?
        private var defersLinks = false
        private let rootLinks = ContentLinkLifetime()
        private var threadLinks: ContentLinkLifetime?
        private var presentsThreadUndo = false
        private var threadStore: CommentThreadStore?
        private var destinationSession: CommentThreadNavigationSession?
        private var hostedDestinationID: CommentThreadTarget.Identity?
        private var allowsEmbeddedInteractivePop = false
        private var embeddedPopInteraction: UIPercentDrivenInteractiveTransition?
        private var reducesMotion = false
        private var ownsKeyboardSafeArea = true
        private var onDismissed: (() -> Void)?
        private var isTransitioning = false
        private var transitionTarget: ObjectIdentifier?
        private var isProgrammaticPop = false
        private var hasCommittedPop = false
        private var isRetired = false
        private var pendingAction: (destination: ObjectIdentifier, perform: @MainActor () -> Void)?

        private var rootVisibility: CommentReplyRootVisibility?

        func update(
            navigation: UINavigationController, intent: CommentZoomPresentation,
            configuration: CommentReplyZoomConfiguration, root: CommentReplyRoot,
            destination: CommentReplyDestination?, environment: CommentFeedEnvironment,
            parentLink: ContentLinkContext?, defersLinks: Bool, threadLinks: ContentLinkLifetime
        ) {
            guard !isRetired else { return }
            self.navigation = navigation
            if self.intent !== intent {
                self.intent?.detach(self)
                cancelPendingAction()
                destinationSession?.end()
                self.intent = intent
                intent.attach(self)
            }
            self.reducesMotion = configuration.reducesMotion
            self.ownsKeyboardSafeArea = configuration.ownsKeyboardSafeArea
            self.allowsEmbeddedInteractivePop = configuration.allowsEmbeddedInteractivePop
            self.onDismissed = configuration.onDismissed
            self.environment = environment
            self.parentLink = parentLink
            self.defersLinks = defersLinks
            self.threadLinks = threadLinks
            self.presentsThreadUndo = configuration.presentsThreadUndo
            if !intent.isPresented { destinationSession?.end() }
            (navigation as? CommentReplyNavigationController)?.allowsInteractivePop = configuration.ownsKeyboardSafeArea
            if destinationContent == nil, destination != nil {
                rootLinks.invalidate()
                environment.coordinator?.contentLinks.cancel(lifetimeID: rootLinks.id)
            }
            destinationContent = destination
            let style = environment.snapshot.colorScheme
            self.destination?.overrideUserInterfaceStyle = style
            self.destination?.view.backgroundColor = commentReplyDestinationSurface(
                ownsKeyboardSafeArea: self.ownsKeyboardSafeArea
            )
            self.root?.view.backgroundColor = .clear
            let rootID = self.root.map(ObjectIdentifier.init)
            let isPopping = isTransitioning && (isProgrammaticPop || transitionTarget == rootID)
            if let controller = self.destination, let destination, !isPopping, intent.isPresented {
                configure(controller, with: destination)
            }
            let controller = self.root ?? root.make()
            controller.overrideUserInterfaceStyle = style
            let rootContext = rootLinks.capture().guarded(by: root.linksCurrent).guarded { [weak self] in
                self?.destinationContent == nil && self?.destination == nil
            }
            let origin = parentLink?.joining(rootContext, presentsFeedback: false) ?? rootContext
            root.update(controller, linkEnvironment(origin: origin, handoff: root.openLink))
            let rootVisible = destination == nil && self.destination == nil
            controller.view.isUserInteractionEnabled = rootVisible
            controller.view.accessibilityElementsHidden = !rootVisible
            if self.root == nil {
                self.root = controller
                navigation.setViewControllers([controller], animated: false)
            }
            reconcile()
        }

        func reconcile() {
            guard !isRetired, !isTransitioning, let navigation, let intent,
                  navigation.viewIfLoaded?.window != nil, let root else { return }
            let animated = !ownsKeyboardSafeArea || !reducesMotion
            if intent.isPresented {
                cancelPendingAction()
                guard destination == nil, navigation.topViewController === root,
                      let destinationContent else { return }
                let controller = makeDestination(content: destinationContent, anchors: intent.anchors)
                destination = controller
                isProgrammaticPop = false
                isTransitioning = true
                navigation.pushViewController(
                    controller, animated: animated
                )
            } else if let destination, navigation.topViewController === destination {
                isProgrammaticPop = true
                isTransitioning = true
                commitPop()
                navigation.popToViewController(
                    root, animated: animated
                )
            }
        }

        func dismissThenPerform(_ action: @escaping @MainActor () -> Void) {
            guard !isRetired, let intent else { return }
            intent.isPresented = false
            destinationSession?.end()
            guard let destination else {
                action()
                return
            }
            pendingAction = (ObjectIdentifier(destination), action)
            reconcile()
        }

        func cancelPendingAction() { pendingAction = nil }

        func suspendDrawer() -> Bool {
            cancelPendingAction()
            rootLinks.invalidate()
            environment.coordinator?.contentLinks.cancel(lifetimeID: rootLinks.id)
            destinationSession?.end()
            // A pop or push can still deliver didShow during the drawer animation.
            onDismissed = nil
            intent?.detach(self)
            intent = nil
            return destination == nil && !isTransitioning
        }

        private func linkEnvironment(origin: ContentLinkContext,
                                     handoff: ((URL, ContentLinkContext) -> Void)? = nil) -> CommentFeedEnvironment {
            var result = environment
            result.openURL = { [weak app = environment.coordinator, upstream = environment.openURL, defersLinks] url in
                guard origin.isCurrent(), let app else { return }
                if let handoff, BiliURLParser.handlesContent(url) || EmoteText.seekSeconds(from: url) != nil {
                    handoff(url, origin)
                } else if !defersLinks && BiliURLParser.handlesContent(url) {
                    app.openContentURL(url, context: origin)
                } else {
                    app.contentLinks.cancel()
                    upstream?(url)
                }
            }
            return result
        }

        private func configure(_ controller: CommentThreadPageController, with content: CommentReplyDestination) {
            guard let threadLinks else { return }
            let target = content.target
            if hostedDestinationID != target.id || destinationSession?.isActive != true
                || (content.retainedStore != nil && content.retainedStore !== threadStore) {
                destinationSession?.end()
                let session = CommentThreadNavigationSession()
                session.setExitHandler { [weak app = environment.coordinator] in
                    threadLinks.invalidate()
                    app?.contentLinks.cancel(lifetimeID: threadLinks.id)
                }
                destinationSession = session
                hostedDestinationID = target.id
                threadStore = content.retainedStore ?? CommentThreadStore()
            }
            guard let store = threadStore, let session = destinationSession else { return }
            let child = threadLinks.capture().guarded(by: content.isCurrent)
            let origin = parentLink?.joining(child, presentsFeedback: true) ?? child
            let input = CommentThreadPageController.Input(
                target: target, upMid: content.upMid, isStandalonePage: false,
                header: content.header, retainedStore: store, onAvatarTap: content.onAvatarTap,
                onComposerExpansionChanged: content.onComposerExpansionChanged, isNavigationCurrent: content.isCurrent,
                navigationSession: session, presentsUndo: presentsThreadUndo
            )
            controller.display(input, environment: linkEnvironment(origin: origin, handoff: content.openLink),
                               animated: !reducesMotion, window: navigation?.viewIfLoaded?.window)
        }

        private func commitPop() {
            guard !hasCommittedPop else { return }
            hasCommittedPop = true
            if intent?.isPresented == true { intent?.isPresented = false }
            destinationSession?.end()
        }

        func installEmbeddedPopGesture(on view: UIView) {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handleEmbeddedPop))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard allowsEmbeddedInteractivePop, !ownsKeyboardSafeArea, !isRetired, !isTransitioning,
                  intent?.isPresented == true, destinationSession?.isActive == true,
                  let navigation, navigation.transitionCoordinator == nil,
                  let destination, navigation.topViewController === destination,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            return isLeadingEdgeHorizontalSwipe(pan, in: view)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer.view is UIScrollView
        }

        @objc private func handleEmbeddedPop(_ pan: UIPanGestureRecognizer) {
            guard let navigation, let view = pan.view else { return }
            let direction: CGFloat = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            let distance = pan.translation(in: view).x * direction
            let progress = min(max(distance / max(view.bounds.width, 1), 0), 1)
            switch pan.state {
            case .began:
                let interaction = UIPercentDrivenInteractiveTransition()
                embeddedPopInteraction = interaction
                if navigation.popViewController(animated: true) == nil { embeddedPopInteraction = nil }
            case .changed:
                embeddedPopInteraction?.update(progress)
            case .ended, .cancelled, .failed:
                guard let interaction = embeddedPopInteraction else { return }
                let velocity = pan.velocity(in: view).x * direction
                if CommentPresentationPop.shouldFinish(state: pan.state, progress: progress, velocity: velocity) {
                    commitPop()
                    interaction.finish()
                } else {
                    interaction.cancel()
                }
            default:
                break
            }
        }

        func navigationController(
            _ navigationController: UINavigationController,
            interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
        ) -> (any UIViewControllerInteractiveTransitioning)? {
            guard !isRetired, navigationController === navigation else { return nil }
            return embeddedPopInteraction
        }

        private func makeDestination(
            content: CommentReplyDestination, anchors: CommentZoomAnchors
        ) -> CommentThreadPageController {
            let controller = CommentThreadPageController()
            configure(controller, with: content)
            controller.overrideUserInterfaceStyle = environment.snapshot.colorScheme
            controller.view.backgroundColor = commentReplyDestinationSurface(
                ownsKeyboardSafeArea: ownsKeyboardSafeArea
            )
            guard ownsKeyboardSafeArea else { return controller }
            let options = UIViewController.Transition.ZoomOptions()
            options.dimmingColor = .clear
            let origin = CommentZoomTouchOrigin(anchors: anchors)
            controller.view.addGestureRecognizer(origin)
            options.interactiveDismissShouldBegin = { [weak self, weak origin, weak controller] context in
                guard let self, !self.reducesMotion else { return false }
                if origin?.permitsDismissal == true, context.velocity.dy > abs(context.velocity.dx) {
                    return true
                }
                guard let view = controller?.viewIfLoaded else { return false }
                return CommentPresentationPop.zoom.startsAtLeadingEdge(
                    x: context.location.x, width: view.bounds.width,
                    isRTL: view.effectiveUserInterfaceLayoutDirection == .rightToLeft,
                    velocityX: context.velocity.dx, velocityY: context.velocity.dy
                )
            }
            if !reducesMotion, let sourceController = root, let source = anchors.transitionSource,
               source.isDescendant(of: sourceController.view) {
                let sourceRoot = sourceController
                let provider: (ReplyZoomContext) -> UIView? = { [weak anchors, weak sourceRoot] context in
                    guard let source = anchors?.transitionSource, let sourceRoot,
                          context.sourceViewController === sourceRoot,
                          source.isDescendant(of: sourceRoot.view) else { return nil }
                    return source
                }
                controller.preferredTransition = .zoom(options: options, sourceViewProvider: provider)
            }
            return controller
        }

        func navigationController(
            _ navigationController: UINavigationController,
            animationControllerFor operation: UINavigationController.Operation,
            from fromVC: UIViewController,
            to toVC: UIViewController
        ) -> (any UIViewControllerAnimatedTransitioning)? {
            guard !isRetired, navigationController === navigation,
                  !ownsKeyboardSafeArea,
                  operation == .push || operation == .pop,
                  fromVC.preferredTransition == nil,
                  toVC.preferredTransition == nil else {
                return nil
            }
            let interaction = embeddedPopInteraction
            return CommentReplySlideAnimator(isPush: operation == .push, reducesMotion: reducesMotion) { [weak self] completed in
                guard !completed, let self, let interaction, self.embeddedPopInteraction === interaction else { return }
                self.restoreCancelledPop()
            }
        }

        func navigationController(
            _ navigationController: UINavigationController,
            willShow viewController: UIViewController, animated: Bool
        ) {
            guard !isRetired, navigationController === navigation else { return }
            // An embedded panel can receive willShow for its initial root without a
            // matching didShow. Only a real reply push or pop needs to block reconcile.
            guard destination != nil else { return }
            isTransitioning = true
            transitionTarget = ObjectIdentifier(viewController)
            if let root, viewController === root, let destination, !hasCommittedPop,
               let transition = navigationController.transitionCoordinator, transition.initiallyInteractive,
               transition.viewController(forKey: .from) === destination,
               transition.viewController(forKey: .to) === root {
                let session = destinationSession
                transition.notifyWhenInteractionChanges { [weak self] context in
                    guard let self, !self.isRetired, self.destinationSession === session,
                          !context.isCancelled else { return }
                    self.commitPop()
                }
                transition.animate(alongsideTransition: nil) { [weak self] context in
                    guard let self, !self.isRetired, self.destinationSession === session,
                          self.transitionTarget == ObjectIdentifier(root), context.isCancelled else { return }
                    self.restoreCancelledPop()
                }
            }
            coordinateRootVisibility(in: navigationController, showing: viewController, animated: animated)
        }

        private func restoreCancelledPop() {
            restoreRootVisibility()
            embeddedPopInteraction = nil
            transitionTarget = nil
            isProgrammaticPop = false
            isTransitioning = false
            // UIKit is still unwinding the cancelled transition in its completion callback.
            Task { @MainActor [weak self] in self?.reconcile() }
        }

        private func coordinateRootVisibility(
            in navigation: UINavigationController, showing controller: UIViewController, animated: Bool
        ) {
            guard let transition = navigation.transitionCoordinator else {
                restoreRootVisibility()
                return
            }
            let transitionID = ObjectIdentifier(transition)
            if rootVisibility?.transitionID == transitionID { return }
            restoreRootVisibility()
            guard ownsKeyboardSafeArea, animated, !reducesMotion, let root, let destination,
                  let fromController = transition.viewController(forKey: .from),
                  let toController = transition.viewController(forKey: .to), toController === controller,
                  (fromController === root && toController === destination)
                    || (fromController === destination && toController === root),
                  let view = root.viewIfLoaded else { return }
            let revealsRoot = toController === root
            if destination.preferredTransition != nil,
               view.mask == nil,
               let source = intent?.anchors.transitionSource,
               source.isDescendant(of: view) {
                installZoomRootMask(
                    in: transition, transitionID: transitionID, view: view, revealsRoot: revealsRoot
                )
                return
            }
        }

        private func installZoomRootMask(
            in transition: UIViewControllerTransitionCoordinator,
            transitionID: ObjectIdentifier,
            view: UIView,
            revealsRoot: Bool
        ) {
            let bounds = view.bounds
            guard bounds.origin.x.isFinite, bounds.origin.y.isFinite,
                  bounds.width.isFinite, bounds.height.isFinite,
                  !bounds.isEmpty else { return }
            let mask = UIView(frame: bounds)
            mask.backgroundColor = .white
            mask.alpha = 0
            let visibility = CommentReplyRootVisibility(
                transitionID: transitionID, view: view, mask: mask, originalMask: view.mask
            )
            rootVisibility = visibility
            let queued = transition.animateAlongsideTransition(in: mask, animation: { [weak self] _ in
                guard let self, self.rootVisibility?.id == visibility.id else { return }
                guard visibility.view.mask === visibility.originalMask else {
                    self.restoreRootVisibility(id: visibility.id)
                    return
                }
                UIView.performWithoutAnimation {
                    visibility.mask.alpha = 0
                    visibility.view.mask = visibility.mask
                }
                if revealsRoot { visibility.mask.alpha = 1 }
            }, completion: { [weak self] _ in
                self?.restoreRootVisibility(id: visibility.id)
            })
            if !queued { restoreRootVisibility(id: visibility.id) }
        }

        private func restoreRootVisibility(id: UUID? = nil) {
            root?.viewIfLoaded?.alpha = 1
            guard let visibility = rootVisibility,
                  id == nil || visibility.id == id else { return }
            rootVisibility = nil
            if visibility.view.mask === visibility.mask {
                UIView.performWithoutAnimation { visibility.view.mask = visibility.originalMask }
            }
        }

        func navigationController(
            _ navigationController: UINavigationController,
            didShow viewController: UIViewController, animated: Bool
        ) {
            guard !isRetired, navigationController === navigation, let intent else { return }
            if let destination, viewController === destination,
               let root, transitionTarget == ObjectIdentifier(root) {
                restoreCancelledPop()
                return
            }
            isTransitioning = false
            transitionTarget = nil
            embeddedPopInteraction = nil
            if let destination, viewController === destination {
                isProgrammaticPop = false
                reconcile()
                return
            }
            if viewController === root {
                // Guarantee root is never left masked to alpha 0 if an interactive zoom transition
                // completion callback was skipped or raced.
                restoreRootVisibility()
            }
            guard viewController === root, let destination,
                  !navigationController.viewControllers.contains(where: { $0 === destination }) else { return }
            // Some system transitions only report completion through didShow.
            commitPop()
            let reopen = intent.isPresented
            let action = !reopen && pendingAction?.destination == ObjectIdentifier(destination)
                ? pendingAction?.perform : nil
            cancelPendingAction()
            destination.tearDown()
            self.destination = nil
            threadStore = nil
            destinationSession = nil
            hostedDestinationID = nil
            hasCommittedPop = false
            isProgrammaticPop = false
            if reopen {
                reconcile()
            } else {
                destinationContent = nil
                root?.view.isUserInteractionEnabled = true
                root?.view.accessibilityElementsHidden = false
                intent.isPresented = false
                onDismissed?()
                action?()
            }
        }

        func retire() {
            guard !isRetired else { return }
            restoreRootVisibility()
            isRetired = true
            destinationSession?.end()
            destinationSession = nil
            embeddedPopInteraction?.cancel()
            embeddedPopInteraction = nil
            cancelPendingAction()
            intent?.detach(self)
            intent = nil
            navigation?.delegate = nil
            onDismissed = nil
            rootLinks.deactivate()
            environment.coordinator?.contentLinks.cancel(lifetimeID: rootLinks.id)
            destination?.tearDown()
            root?.tearDown()
            threadLinks = nil
            threadStore = nil
            parentLink = nil
            environment = .init()
            destinationContent = nil
            destination = nil
            root = nil
            navigation = nil
        }
    }
}

private struct CommentReplyRootVisibility {
    let id = UUID()
    let transitionID: ObjectIdentifier
    let view: UIView
    let mask: UIView
    let originalMask: UIView?
}

@MainActor
final class CommentReplyNavigationController: UINavigationController, UIGestureRecognizerDelegate {
    // Side panels have already been constrained to their parent's safe area.
    var usesPanelWidth = false
    private let stackCoordinator = CommentReplyStack.Coordinator()
    var allowsInteractivePop = false
    private(set) var needsReplacement = false

    func drawerWillClose() {
        needsReplacement = !stackCoordinator.suspendDrawer()
    }

    func apply(_ stack: CommentReplyStack) {
        loadViewIfNeeded()
        overrideUserInterfaceStyle = stack.environment.snapshot.colorScheme
        let content = stack.content
        stackCoordinator.update(
            navigation: self, intent: content.presentation,
            configuration: stack.configuration,
            root: content.root, destination: content.destination, environment: stack.environment,
            parentLink: stack.parentLink, defersLinks: stack.defersLinks, threadLinks: stack.threadLinks
        )
    }

    func retire() { stackCoordinator.retire() }

    override func viewDidLoad() {
        super.viewDidLoad()
        setNavigationBarHidden(true, animated: false)
        view.backgroundColor = .clear
        view.clipsToBounds = true
        delegate = stackCoordinator
        stackCoordinator.installEmbeddedPopGesture(on: view)
        interactivePopGestureRecognizer?.isEnabled = true
        interactivePopGestureRecognizer?.delegate = self
        if #available(iOS 26.0, *), let contentPop = interactiveContentPopGestureRecognizer {
            contentPop.isEnabled = true
            contentPop.delegate = self
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        stackCoordinator.reconcile()
    }

    private var canBeginInteractivePop: Bool {
        allowsInteractivePop
            && viewControllers.count > 1
            && transitionCoordinator == nil
            && topViewController?.preferredTransition == nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === interactivePopGestureRecognizer {
            return canBeginInteractivePop
        }
        if #available(iOS 26.0, *), gestureRecognizer === interactiveContentPopGestureRecognizer {
            guard canBeginInteractivePop, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
                return false
            }
            return isLeadingEdgeHorizontalSwipe(pan, in: pan.view ?? view)
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === interactivePopGestureRecognizer {
            if #available(iOS 26.0, *), otherGestureRecognizer === interactiveContentPopGestureRecognizer {
                return true
            }
            return otherGestureRecognizer.view is UIScrollView
        }
        if #available(iOS 26.0, *), gestureRecognizer === interactiveContentPopGestureRecognizer {
            return otherGestureRecognizer.view is UIScrollView
        }
        return false
    }

}

@MainActor
private func isLeadingEdgeHorizontalSwipe(_ pan: UIPanGestureRecognizer, in view: UIView) -> Bool {
    let velocity = pan.velocity(in: view)
    return CommentPresentationPop.pan.startsAtLeadingEdge(
        x: pan.location(in: view).x - pan.translation(in: view).x, width: view.bounds.width,
        isRTL: view.effectiveUserInterfaceLayoutDirection == .rightToLeft,
        velocityX: velocity.x, velocityY: velocity.y
    )
}

private func commentReplyDestinationSurface(ownsKeyboardSafeArea: Bool) -> UIColor {
    ownsKeyboardSafeArea ? .secondarySystemGroupedBackground : .clear
}

@MainActor
private final class CommentReplySlideAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let isPush: Bool
    private let reducesMotion: Bool
    private let onCompletion: (Bool) -> Void

    init(isPush: Bool, reducesMotion: Bool, onCompletion: @escaping (Bool) -> Void) {
        self.isPush = isPush
        self.reducesMotion = reducesMotion
        self.onCompletion = onCompletion
        super.init()
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        reducesMotion ? 0.18 : 0.28
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let toVC = transitionContext.viewController(forKey: .to),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view,
              let toView = transitionContext.view(forKey: .to) ?? toVC.view else {
            transitionContext.completeTransition(false)
            onCompletion(false)
            return
        }

        let container = transitionContext.containerView
        container.clipsToBounds = true
        container.backgroundColor = .clear

        let finalFrame = transitionContext.finalFrame(for: toVC)
        let targetFrame = finalFrame.isEmpty ? container.bounds : finalFrame
        toView.frame = targetFrame
        if toView.superview !== container {
            container.addSubview(toView)
        }

        let width = targetFrame.width > 0 ? targetFrame.width : container.bounds.width
        let slide = container.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -width : width
        UIView.performWithoutAnimation {
            toView.layoutIfNeeded()
            fromView.transform = .identity
            fromView.alpha = 1
            if reducesMotion {
                toView.transform = .identity
            } else {
                toView.transform = CGAffineTransform(translationX: isPush ? slide : -slide, y: 0)
            }
            toView.alpha = 0
        }

        let duration = transitionDuration(using: transitionContext)
        let fromEndX = isPush ? -slide : slide
        let curve: UIView.AnimationOptions = transitionContext.isInteractive ? .curveLinear : .curveEaseOut
        UIView.animate(withDuration: duration, delay: 0, options: curve) {
            if !self.reducesMotion {
                fromView.transform = CGAffineTransform(translationX: fromEndX, y: 0)
            }
            fromView.alpha = 0
            toView.transform = .identity
            toView.alpha = 1
        } completion: { _ in
            let completed = !transitionContext.transitionWasCancelled
            fromView.transform = .identity
            fromView.alpha = 1
            toView.transform = .identity
            toView.alpha = 1
            if !completed {
                toView.removeFromSuperview()
            }
            transitionContext.completeTransition(completed)
            self.onCompletion(completed)
        }
    }
}
