import UIKit

@MainActor
final class PlayerFullscreenHostCoordinator: UIViewController, PlayerFullscreenPresentation {
    private var context: PlayerScreenPresentationContext
    let sceneID: UUID?
    private weak var navigation: AppCoordinator?
    private weak var liveRoom: LiveRoomViewModel?
    private var receipt: PlayerPresentationReceipt?
    private weak var host: PlayerFullscreenHostController?
    private var reservedHost: PlayerFullscreenHostController?
    private weak var fullscreenKeyboardController: PlayerKeyboardCommandsViewController?

    private var machine = FullscreenTransitionMachine()
    private var rotationFallbackTask: Task<Void, Never>?
    private var enterAttachmentWaitTask: Task<Void, Never>?
    private var inlineReattachWaitTask: Task<Void, Never>?

    private static let enterAttachmentTimeout: Duration = .milliseconds(100)
    private static let inlineReattachTimeout: Duration = .milliseconds(120)

    init(
        context: PlayerScreenPresentationContext,
        navigation: AppCoordinator,
        liveRoom: LiveRoomViewModel?,
        sceneID: UUID?
    ) {
        self.context = context
        self.navigation = navigation
        self.liveRoom = liveRoom
        self.sceneID = sceneID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("PlayerFullscreenHostCoordinator is created in code only")
    }

    func update(context: PlayerScreenPresentationContext) {
        if self.context.hostKey != context.hostKey {
            if let receipt {
                PlayerViewModel.shared.unregisterFullscreenPresentation(self, receipt: receipt)
            }
            self.context = context
            receipt = nil
            apply(machine.resetForHostKeyChange())
        } else if self.context != context {
            self.context = context
        }
        fullscreenKeyboardController?.update(
            context: self.context,
            coordinator: navigation,
            isFullscreenPresentationActive: true
        )
        registerIfCurrent()
    }

    private func registerIfCurrent() {
        guard routeIsActive, PlayerViewModel.shared.isCurrentPresentationContext(context) else { return }
        receipt = PlayerViewModel.shared.registerFullscreenPresentation(self, context: context)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        registerIfCurrent()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil { registerIfCurrent() } else { tearDown() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        registerIfCurrent()
        reconcile()
    }

    var routeIsActive: Bool {
        navigation?.isActivePlayerRoute(context.route, position: context.position) == true
            && PlayerViewModel.shared.routeOwnership.ownsScene(sceneID)
    }

    private var isCurrent: Bool {
        guard let receipt else { return false }
        return PlayerViewModel.shared.isCurrentPresentation(self, receipt: receipt)
    }

    func accepts(_ controller: PlayerFullscreenHostController) -> Bool {
        isCurrent && host === controller && controller.receipt == receipt
    }

    var coverage: PlayerPresentationCoverage {
        guard isCurrent, let controller = host else { return .none }
        return PlayerPresentationHostPresence.coverage(of: controller, entering: machine.isEntering)
    }

    var hasPresentedHost: Bool { host != nil }

    private var modalPresentingAncestor: UIViewController? {
        guard viewIfLoaded?.window != nil else { return nil }
        var current: UIViewController = self
        while let parent = current.parent {
            current = parent
        }
        return current
    }

    func isCurrentHost(_ identity: UUID) -> Bool {
        isCurrent && host?.identity == identity
    }

    private func makeEnvironment(for controller: PlayerFullscreenHostController? = nil) -> FullscreenTransitionMachine.Environment {
        let target = controller ?? host
        let player = PlayerViewModel.shared
        let ownerLease = receipt?.context.ownerLease
        let window = target?.viewIfLoaded?.window ?? AppWindowMetrics.current
        let supportsOrientationLock = DeviceCapability.supportsOrientationLock(for: window)
        return FullscreenTransitionMachine.Environment(
            supportsOrientationLock: supportsOrientationLock,
            wantsFullscreen: player.isFullscreen,
            isPortraitContent: player.isPortraitContent,
            hostIsPresented: target?.presentingViewController != nil,
            hasUsableFullscreenSurface: ownerLease.map {
                player.hasUsableRenderAttachment(forRole: .fullscreen, ownerLease: $0)
            } ?? false,
            hasUsableInlineSurface: ownerLease.map {
                player.hasUsableRenderAttachment(forRole: .inline, ownerLease: $0)
            } ?? false,
            hasTransitionCover: target?.hasTransitionCover ?? false,
            sceneWillRotate: { [weak self] mask in
                self?.sceneWillRotate(to: mask) ?? false
            }
        )
    }

    private func cancelHandoffWaitTasks() {
        enterAttachmentWaitTask?.cancel()
        enterAttachmentWaitTask = nil
        inlineReattachWaitTask?.cancel()
        inlineReattachWaitTask = nil
    }

    private func cancelRotationFallbackTask() {
        rotationFallbackTask?.cancel()
        rotationFallbackTask = nil
    }

    // MARK: - Presentation Protocol

    func reserveHost(
        receipt: PlayerPresentationReceipt,
        transitionCover: PlayerFullscreenTransitionCover?
    ) -> Bool {
        guard self.receipt == receipt, isCurrent, !machine.isDismissalInFlight else { return false }
        if let existingHost = host,
           machine.isLeaving,
           existingHost.presentingViewController != nil {
            let effects = machine.reenterLeavingHost(
                hostID: existingHost.identity,
                hasTransitionCoverToInstall: transitionCover != nil,
                env: makeEnvironment(for: existingHost)
            )
            guard !effects.isEmpty else { return false }
            apply(effects, transitionCover: transitionCover)
            return true
        }
        guard host == nil,
              presentedViewController == nil,
              let presenter = modalPresentingAncestor,
              presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil,
              !presenter.isBeingPresented,
              !presenter.isBeingDismissed else { return false }
        let controller = PlayerFullscreenHostController(
            receipt: receipt,
            presenter: self,
            liveRoom: liveRoom,
            initialInlineSnapshot: PlayerViewModel.shared.inlineStageSnapshot,
            initialTransitionCover: transitionCover
        )
        controller.transitioningDelegate = self
        reservedHost = controller
        host = controller
        apply(machine.reserveNewHost(hostID: controller.identity))
        return true
    }

    func cancelReservedHost(receipt: PlayerPresentationReceipt) {
        guard self.receipt == receipt, isCurrent, machine.isEntering,
              let controller = host else { return }
        apply(machine.cancelReservedHost(
            hostID: controller.identity,
            hostIsPresented: controller.presentingViewController != nil
        ))
    }

    func reconcile() {
        guard isCurrent else { return }
        apply(machine.reconcile(env: makeEnvironment()))
    }

    func applyOrientation(mask: UIInterfaceOrientationMask, label: String) {
        guard isCurrent else { return }
        var env = makeEnvironment()
        env.supportsOrientationLock = DeviceCapability.supportsOrientationLock
        apply(machine.applyOrientation(mask: mask, label: label, env: env))
    }

    func surfaceAttachmentDidChange() {
        guard isCurrent, let controller = host, receipt != nil else { return }
        apply(machine.surfaceAttachmentChanged(
            hostID: controller.identity,
            env: makeEnvironment(for: controller)
        ))
    }

    func relinquishForOwnerReplacement() {
        let outgoingHost = host
        let hostIsPresented = outgoingHost?.presentingViewController != nil
        let effects = machine.relinquishForOwnerReplacement(hostIsPresented: hostIsPresented)
        apply(effects, outgoingHost: outgoingHost)
    }

    // MARK: - Effect Interpreter

    private func apply(
        _ effects: [FullscreenTransitionMachine.Effect],
        transitionCover: PlayerFullscreenTransitionCover? = nil,
        outgoingHost: PlayerFullscreenHostController? = nil
    ) {
        for effect in effects {
            switch effect {
            case .cancelHandoffWaitTasks:
                cancelHandoffWaitTasks()

            case .cancelRotationFallback:
                cancelRotationFallbackTask()

            case .cancelHostActiveTransition(let hostID):
                if let controller = host, controller.identity == hostID {
                    controller.cancelActiveTransition()
                }

            case .installTransitionCoverIfNeeded(let hostID):
                if let controller = host, controller.identity == hostID,
                   let transitionCover, !controller.hasTransitionCover {
                    controller.installTransitionCover(transitionCover)
                }

            case .clearTransitionCover(let hostID):
                if let controller = host ?? outgoingHost, controller.identity == hostID {
                    controller.clearTransitionCover()
                }

            case .scheduleClearTransitionCover(let hostID, let generation):
                guard let controller = host, controller.identity == hostID else { continue }
                DispatchQueue.main.async { [weak self, weak controller] in
                    MainActor.assumeIsolated {
                        guard let self, let controller,
                              self.accepts(controller),
                              self.machine.handoffWaitGeneration == generation,
                              (self.machine.isEntering || self.machine.isFullscreen) else { return }
                        controller.clearTransitionCover()
                    }
                }

            case .syncTransitionState(let hostID, let phase):
                PlayerFullscreenTransitionState.shared.update(hostID: hostID, phase: phase)

            case .clearTransitionState(let hostID):
                PlayerFullscreenTransitionState.shared.clear(matching: hostID)

            case .presentReservedHost(let hostID):
                if let controller = reservedHost, controller.identity == hostID {
                    presentReservedHost(controller)
                }

            case .startEnterSurfaceTimeout(let hostID, let generation):
                guard let controller = host, controller.identity == hostID else { continue }
                enterAttachmentWaitTask = Task { @MainActor [weak self, weak controller] in
                    try? await Task.sleep(for: Self.enterAttachmentTimeout)
                    guard !Task.isCancelled, let self, let controller,
                          self.accepts(controller),
                          self.machine.isAwaitingEnterSurface,
                          self.machine.handoffWaitGeneration == generation else { return }
                    PlayerLog.log("[Fullscreen] enter surface wait timeout — continuing transition")
                    self.apply(self.machine.finishEnterSurfaceReadiness(
                        hostID: controller.identity,
                        generation: generation,
                        reason: "timeout",
                        env: self.makeEnvironment(for: controller)
                    ))
                }

            case .scheduleEnterSurfaceReadyCommit(let hostID, let generation, let reason):
                guard let controller = host, controller.identity == hostID else { continue }
                DispatchQueue.main.async { [weak self, weak controller] in
                    MainActor.assumeIsolated {
                        guard let self, let controller, self.accepts(controller) else { return }
                        self.apply(self.machine.finishEnterSurfaceReadiness(
                            hostID: controller.identity,
                            generation: generation,
                            reason: reason,
                            env: self.makeEnvironment(for: controller)
                        ))
                    }
                }

            case .beginEnterAnimation(let hostID):
                if let controller = host, controller.identity == hostID {
                    runEnterAnimation(controller)
                }

            case .beginLeaveAnimation(let hostID):
                if let controller = host, controller.identity == hostID {
                    runLeaveAnimation(controller)
                }

            case .completeLeaveAndDismiss(let hostID, let source):
                if let controller = host, controller.identity == hostID {
                    completeLeaveAndDismiss(controller, source: source)
                }

            case .startInlineReattachTimeout(let hostID, let generation, let source):
                guard let controller = host, controller.identity == hostID else { continue }
                inlineReattachWaitTask = Task { @MainActor [weak self, weak controller] in
                    try? await Task.sleep(for: Self.inlineReattachTimeout)
                    guard !Task.isCancelled, let self, let controller,
                          self.host === controller,
                          self.machine.isAwaitingInlineSurface,
                          self.machine.handoffWaitGeneration == generation else { return }
                    PlayerLog.log("[Fullscreen] inline reattach wait timeout — dismissing host")
                    self.apply(self.machine.finishInlineReattach(
                        hostID: controller.identity,
                        generation: generation,
                        source: "\(source)-timeout",
                        env: self.makeEnvironment(for: controller)
                    ))
                }

            case .scheduleInlineReattachDismissal(let hostID, let generation, let source):
                guard let controller = host, controller.identity == hostID else { continue }
                DispatchQueue.main.async { [weak self, weak controller] in
                    MainActor.assumeIsolated {
                        guard let self, let controller, self.host === controller else { return }
                        self.apply(self.machine.finishInlineReattach(
                            hostID: controller.identity,
                            generation: generation,
                            source: source,
                            env: self.makeEnvironment(for: controller)
                        ))
                    }
                }

            case .dismissHost(let hostID, let animated):
                if let controller = host ?? outgoingHost, controller.identity == hostID {
                    controller.dismiss(animated: animated) { [weak self, weak controller] in
                        guard let self, let controller else { return }
                        self.hostDidDismiss(controller, source: "completion")
                    }
                }

            case .finalizeHostDismissal(let hostID, _, let clearSessionState):
                finalizeHostDismissal(hostID: hostID, clearSessionState: clearSessionState)

            case .cancelUnpresentedReservedHost(let hostID):
                if host?.identity == hostID {
                    host = nil
                }
                if reservedHost?.identity == hostID {
                    reservedHost = nil
                }
                detachFullscreenKeyboardController()

            case .applySceneOrientation(let request, let generation, let willRotate, let reason):
                performSceneOrientationRequest(request, generation: generation, willRotate: willRotate, reason: reason)

            case .activateFullscreenKeyboard:
                fullscreenKeyboardController?.activateForFullscreenPresentation()

            case .relinquishCleanup(_, let dismissHost):
                performRelinquishCleanup(outgoingHost: outgoingHost, dismissHost: dismissHost)

            case .reconcile:
                reconcile()

            case .log(let event, let detail):
                logEvent(event, detail: detail)
            }
        }
    }

    // MARK: - Host Operations

    private func presentReservedHost(_ controller: PlayerFullscreenHostController) {
        guard let receipt, accepts(controller) else { return }
        guard presentedViewController == nil,
              let presenter = modalPresentingAncestor,
              presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil,
              !presenter.isBeingPresented,
              !presenter.isBeingDismissed else {
            PlayerViewModel.shared.exitFullscreen(presentation: self, receipt: receipt)
            cancelReservedHost(receipt: receipt)
            reconcile()
            return
        }
        reservedHost = nil
        apply(machine.beginPresent(hostID: controller.identity))
        presenter.present(controller, animated: false) { [weak self, weak controller] in
            guard let self, let controller else { return }
            guard self.accepts(controller) else {
                if controller.presentingViewController != nil, !controller.isBeingDismissed {
                    controller.dismiss(animated: false)
                }
                return
            }
            guard controller.presentingViewController != nil,
                  controller.viewIfLoaded?.window != nil else {
                PlayerViewModel.shared.exitFullscreen(presentation: self, receipt: receipt)
                var env = self.makeEnvironment(for: controller)
                env.hostIsPresented = false
                self.apply(self.machine.presentCompleted(
                    hostID: controller.identity,
                    env: env
                ))
                return
            }
            controller.prepareContentForWindowPresentation()
            self.attachFullscreenKeyboardControllerIfNeeded(to: controller)
            self.apply(self.machine.presentCompleted(
                hostID: controller.identity,
                env: self.makeEnvironment(for: controller)
            ))
        }
        if controller.presentingViewController == nil, accepts(controller) {
            PlayerViewModel.shared.exitFullscreen(presentation: self, receipt: receipt)
            apply(machine.presentCompleted(
                hostID: controller.identity,
                env: makeEnvironment(for: controller)
            ))
        }
    }

    private func runEnterAnimation(_ controller: PlayerFullscreenHostController) {
        guard accepts(controller) else { return }
        controller.animateEnter { [weak self, weak controller] completed in
            guard let self, let controller, self.accepts(controller) else { return }
            self.apply(self.machine.enterAnimationCompleted(
                hostID: controller.identity,
                completed: completed,
                wantsFullscreen: PlayerViewModel.shared.isFullscreen
            ))
        }
    }

    private func runLeaveAnimation(_ controller: PlayerFullscreenHostController) {
        guard accepts(controller) else { return }
        if controller.presentingViewController == nil {
            completeLeaveAndDismiss(controller, source: "unsubmitted")
            return
        }
        let snapshot = PlayerViewModel.shared.inlineStageSnapshot
        if controller.usesFadeOutLeave(to: snapshot),
           let receipt,
           PlayerViewModel.shared.isCurrentOwner(receipt.context.ownerLease),
           PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen {
            if controller.isStageVisuallyVisible,
               !controller.hasTransitionCover,
               let cover = PlayerViewModel.shared.captureFullscreenTransitionCover() {
                controller.installTransitionCover(cover)
            }
            _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: receipt.context.ownerLease, to: .inline)
        }
        controller.animateLeave(to: snapshot) { [weak self, weak controller] completed in
            guard let self, let controller, self.accepts(controller) else { return }
            self.apply(self.machine.leaveAnimationCompleted(
                hostID: controller.identity,
                completed: completed,
                wantsFullscreen: PlayerViewModel.shared.isFullscreen
            ))
        }
    }

    private func completeLeaveAndDismiss(_ controller: PlayerFullscreenHostController, source: String) {
        guard host === controller, !machine.isDismissalInFlight, !machine.isAwaitingInlineSurface else { return }
        if controller.presentingViewController == nil {
            if let receipt,
               PlayerViewModel.shared.isCurrentOwner(receipt.context.ownerLease),
               PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen {
                _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: receipt.context.ownerLease, to: .inline)
            }
            hostDidDismiss(controller, source: source)
            return
        }

        if accepts(controller),
           let receipt,
           controller.isViewLoaded,
           controller.view.window != nil,
           PlayerViewModel.shared.isCurrentOwner(receipt.context.ownerLease) {
            let isFullscreenSlot = PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen
            let expectsInlineAttachment = PlayerViewModel.shared.currentURL != nil
                || PlayerViewModel.shared.retainsRecoveryRenderContainer(owner: receipt.context.ownerLease.owner)
            let needsInlineReattach = isFullscreenSlot
                || (expectsInlineAttachment
                    && !PlayerViewModel.shared.hasUsableRenderAttachment(
                        forRole: .inline,
                        ownerLease: receipt.context.ownerLease
                    ))
            if needsInlineReattach {
                if controller.isStageVisuallyVisible,
                   !controller.hasTransitionCover,
                   let cover = PlayerViewModel.shared.captureFullscreenTransitionCover() {
                    controller.installTransitionCover(cover)
                }
                if isFullscreenSlot {
                    _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: receipt.context.ownerLease, to: .inline)
                }
                apply(machine.beginInlineReattachWait(
                    hostID: controller.identity,
                    source: source,
                    env: makeEnvironment(for: controller)
                ))
                return
            }
        }

        if let receipt,
           PlayerViewModel.shared.isCurrentOwner(receipt.context.ownerLease),
           PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen {
            _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: receipt.context.ownerLease, to: .inline)
        }
        apply(machine.beginDismissal(hostID: controller.identity))
    }

    private func finalizeHostDismissal(hostID: UUID, clearSessionState: Bool) {
        if clearSessionState, let receipt {
            if PlayerViewModel.shared.isCurrentOwner(receipt.context.ownerLease),
               PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen {
                _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: receipt.context.ownerLease, to: .inline)
            }
            PlayerViewModel.shared.exitFullscreen(presentation: self, receipt: receipt)
        }
        if host?.identity == hostID {
            host = nil
        }
        if reservedHost?.identity == hostID {
            reservedHost = nil
        }
        detachFullscreenKeyboardController()
        if clearSessionState {
            FullscreenLoginHandoff.shared.release()
        }
        NotificationCenter.default.post(
            name: PlayerKeyboardShortcutPolicy.fullscreenHostDidDismissNotification,
            object: nil
        )
    }

    private func performRelinquishCleanup(
        outgoingHost: PlayerFullscreenHostController?,
        dismissHost: Bool
    ) {
        reservedHost = nil
        outgoingHost?.cancelActiveTransition()
        outgoingHost?.clearTransitionCover()
        if DeviceCapability.supportsOrientationLock, AppOrientation.shared.mask != .portrait {
            AppOrientation.shared.set(.portrait)
            let window = outgoingHost?.viewIfLoaded?.window ?? AppWindowMetrics.current
            window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: [])) { _ in }
        }
        if PlayerViewModel.shared.isCurrentOwner(context.ownerLease),
           PlayerViewModel.shared.activeSurfaceLease?.role == .fullscreen {
            _ = PlayerViewModel.shared.handoffSurfaceSlot(ownerLease: context.ownerLease, to: .inline)
        }
        guard let controller = outgoingHost else { return }
        if controller.presentingViewController == nil {
            host = nil
        } else if dismissHost {
            controller.dismiss(animated: false) { [weak self, weak controller] in
                guard let self, let controller else { return }
                self.hostDidDismiss(controller, source: "completion")
            }
        }
    }

    func hostDidDismiss(_ controller: PlayerFullscreenHostController, source: String) {
        guard host === controller else { return }
        let current = accepts(controller)
        apply(machine.hostDidDismiss(
            hostID: controller.identity,
            isCurrentCoordinator: current,
            source: source
        ), outgoingHost: controller)
    }

    func hostDidDisappear(_ controller: PlayerFullscreenHostController) {
        hostDidDismiss(controller, source: "viewDidDisappear")
    }

    // MARK: - Rotation Callbacks

    func acceptsRotationPinning(_ controller: PlayerFullscreenHostController, generation: UInt64) -> Bool {
        accepts(controller) && machine.acceptsRotationPinning(hostID: controller.identity, generation: generation)
    }

    func hostRotationWillBegin(
        _ controller: PlayerFullscreenHostController,
        to size: CGSize
    ) -> PlayerFullscreenHostController.RotationPlan {
        guard accepts(controller) else {
            return .init(generation: 0, mode: .steadyFullscreen)
        }
        var env = makeEnvironment(for: controller)
        env.supportsOrientationLock = DeviceCapability.supportsOrientationLock
        let isLandscapeSize = size.width > size.height
        let (decision, effects) = machine.hostRotationWillBegin(
            hostID: controller.identity,
            isLandscapeSize: isLandscapeSize,
            env: env
        )
        apply(effects)
        switch decision.mode {
        case .steady:
            return .init(generation: decision.generation, mode: .steadyFullscreen)
        case .entering:
            return .init(generation: decision.generation, mode: .entering)
        case .leaving:
            return .init(
                generation: decision.generation,
                mode: .leaving(PlayerViewModel.shared.inlineStageSnapshot)
            )
        }
    }

    func hostDidCompleteRotation(
        _ controller: PlayerFullscreenHostController,
        completedMode: PlayerFullscreenHostController.RotationTransitionKind,
        generation: UInt64,
        cancelled: Bool
    ) {
        guard accepts(controller) else { return }
        let mode: FullscreenTransitionMachine.RotationMode = switch completedMode {
        case .entering: .entering
        case .leaving: .leaving
        case .steadyFullscreen: .steady
        }
        let effects = machine.hostDidCompleteRotation(
            hostID: controller.identity,
            completedMode: mode,
            generation: generation,
            cancelled: cancelled,
            env: makeEnvironment(for: controller)
        )
        apply(effects)
    }

    func hostWillDisappear(_ controller: PlayerFullscreenHostController) {
        guard accepts(controller), let receipt,
              controller.isBeingDismissed || controller.presentingViewController == nil else { return }
        PlayerViewModel.shared.exitFullscreen(presentation: self, receipt: receipt)
    }

    private func sceneWillRotate(to mask: UIInterfaceOrientationMask) -> Bool {
        guard DeviceCapability.supportsOrientationLock else { return false }
        let window = host?.viewIfLoaded?.window ?? AppWindowMetrics.current
        guard let scene = window?.windowScene else { return false }
        let current = Self.interfaceOrientationMask(for: scene.interfaceOrientation)
        return !current.isEmpty && !mask.contains(current)
    }

    private func performSceneOrientationRequest(
        _ request: FullscreenTransitionMachine.OrientationRequest,
        generation expectedGeneration: UInt64,
        willRotate: Bool,
        reason: String
    ) {
        guard isCurrent, let receipt else { return }
        let window = host?.viewIfLoaded?.window ?? AppWindowMetrics.current
        AppOrientation.shared.set(request.mask)
        host?.setNeedsUpdateOfSupportedInterfaceOrientations()
        window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        logEvent("sceneRotationRequested", detail: "mask:\(request.label),why:\(reason)")
        let rotatingHost = host
        if willRotate, let rotatingHost {
            scheduleRotationFallback(for: rotatingHost, expectedGeneration: expectedGeneration)
        }
        window?.windowScene?.requestGeometryUpdate(
            // The supported mask already constrains the cover. Leave the scene
            // preference unset so it cannot outlive the fullscreen session.
            .iOS(interfaceOrientations: [])
        ) { [weak self, weak rotatingHost] error in
            guard let self, self.receipt == receipt, self.isCurrent,
                  let rotatingHost, self.accepts(rotatingHost) else { return }
            PlayerLog.log("[Fullscreen] scene rotation rejected mask=\(request.label) error=\(error.localizedDescription)")
            self.apply(self.machine.rotationRejected(
                hostID: rotatingHost.identity,
                generation: expectedGeneration
            ))
        }
    }

    private func scheduleRotationFallback(
        for rotatingHost: PlayerFullscreenHostController,
        expectedGeneration: UInt64
    ) {
        rotationFallbackTask = Task { @MainActor [weak self, weak rotatingHost] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, let rotatingHost,
                  self.accepts(rotatingHost),
                  self.machine.rotationInFlight,
                  self.machine.rotationGeneration == expectedGeneration else { return }
            PlayerLog.log("[Fullscreen] rotation fallback triggered phase=\(self.machine.phase)")
            self.rotationFallbackTask = nil
            self.apply(self.machine.rotationFallbackTimedOut(
                hostID: rotatingHost.identity,
                generation: expectedGeneration
            ))
        }
    }

    // MARK: - Keyboard Commands

    private func attachFullscreenKeyboardControllerIfNeeded(
        to controller: PlayerFullscreenHostController
    ) {
        if let existing = fullscreenKeyboardController, existing.parent === controller {
            controller.keyboardController = existing
            existing.update(
                context: context,
                coordinator: navigation,
                isFullscreenPresentationActive: true
            )
            existing.activateForFullscreenPresentation()
            return
        }
        detachFullscreenKeyboardController()
        let keyboardController = PlayerKeyboardCommandsViewController(
            scope: .fullscreen,
            context: context,
            coordinator: navigation,
            isFullscreenPresentationActive: true
        )
        controller.addChild(keyboardController)
        keyboardController.view.frame = .zero
        controller.view.addSubview(keyboardController.view)
        keyboardController.didMove(toParent: controller)
        controller.keyboardController = keyboardController
        fullscreenKeyboardController = keyboardController
        keyboardController.activateForFullscreenPresentation()
    }

    private func detachFullscreenKeyboardController() {
        host?.keyboardController = nil
        guard let keyboardController = fullscreenKeyboardController else { return }
        fullscreenKeyboardController = nil
        if let hostParent = keyboardController.parent as? PlayerFullscreenHostController {
            hostParent.keyboardController = nil
        }
        if keyboardController.isFirstResponder {
            keyboardController.resignFirstResponder()
        }
        keyboardController.willMove(toParent: nil)
        keyboardController.viewIfLoaded?.removeFromSuperview()
        keyboardController.removeFromParent()
    }

    func tearDown() {
        if let receipt {
            PlayerViewModel.shared.unregisterFullscreenPresentation(self, receipt: receipt)
        }
        relinquishForOwnerReplacement()
    }

    // MARK: - Reporting

    private func logEvent(_ event: String, detail: String? = nil) {
        guard PlayerLog.isCapturing else { return }
        let window = AppWindowMetrics.current
        var line = "[Fullscreen] host event=\(event)"
        if let hostView = host?.viewIfLoaded {
            line += " hostOnWindow=\(hostView.window != nil ? "y" : "n")"
        } else {
            line += " hostOnWindow=n/a"
        }
        line += " presenterOffWindow=\(viewIfLoaded?.window == nil ? "y" : "n")"
        line += " mask=\(Self.maskLabel(AppOrientation.shared.mask))"
        let scene = (host?.viewIfLoaded?.window ?? window)?.windowScene
        line += " orient=\(scene.map { Self.orientationLabel($0.interfaceOrientation) } ?? "n/a")"
        let player = PlayerViewModel.shared
        line += " vmFS=\(player.isFullscreen ? "y" : "n")"
        line += " play=\(player.isPlaying ? "y" : "n")"
        line += " mt=\(String(format: "%.2f", player.mediaTime))"
        line += " detail=\(detail ?? "-")"
        PlayerLog.log(line)
    }

    private static func maskLabel(_ mask: UIInterfaceOrientationMask) -> String {
        switch mask {
        case .landscape: "landscape"
        case .portrait: "portrait"
        case .all: "all"
        case .allButUpsideDown: "allButUpsideDown"
        default: "other"
        }
    }

    private static func orientationLabel(_ orientation: UIInterfaceOrientation) -> String {
        switch orientation {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeLeft: "landscapeLeft"
        case .landscapeRight: "landscapeRight"
        case .unknown: "unknown"
        @unknown default: "unknown"
        }
    }

    private static func interfaceOrientationMask(for orientation: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch orientation {
        case .portrait: .portrait
        case .portraitUpsideDown: .portraitUpsideDown
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        case .unknown: []
        @unknown default: []
        }
    }
}

// MARK: - Transition

extension PlayerFullscreenHostCoordinator: UIViewControllerTransitioningDelegate {
    func animationController(
        forDismissed _: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        PlayerFullscreenDismissAnimator()
    }
}
