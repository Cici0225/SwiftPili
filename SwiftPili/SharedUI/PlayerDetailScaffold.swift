import Observation
import SwiftUI
import UIKit

enum PlayerDetailSurfacePolicy {
    @MainActor
    static func hostOwnsInlineSurface(
        player: PlayerViewModel,
        lease: PlayerOwnerLease?
    ) -> Bool {
        guard player.isFullscreenPresentationActive,
              let lease,
              player.isCurrentOwner(lease) else { return false }
        return player.activeSurfaceLease?.ownerLease == lease
            && player.activeSurfaceLease?.role == .fullscreen
    }

    @MainActor
    static func hasUsableInlineExitChrome(
        player: PlayerViewModel,
        lease: PlayerOwnerLease?,
        expectedMode: PlayerMode
    ) -> Bool {
        guard let lease, player.isCurrentOwner(lease) else { return false }
        return player.mode == expectedMode
            && player.activeSurfaceLease?.ownerLease == lease
            && player.activeSurfaceLease?.role == .inline
            && player.error == nil
            && player.videoPresentationFailureMessage == nil
            && player.currentURL != nil
    }
}

struct PlayerDetailContainerMetrics: Equatable, Sendable {
    @MainActor
    private static var lastMeasuredSizeForWindow: (windowSize: CGSize, detailSize: CGSize)?

    var containerSize: CGSize
    var wideContainerHeight: CGFloat
    var isKeyboardDocked = false

    @MainActor
    init(initialBounds: CGRect? = nil) {
        if let explicitBounds = initialBounds {
            containerSize = explicitBounds.size
            wideContainerHeight = explicitBounds.height
            return
        }
        let windowBounds = WindowMetricsFallback.currentBounds
        if let cached = Self.lastMeasuredSizeForWindow,
           abs(cached.windowSize.width - windowBounds.width) < 1,
           abs(cached.windowSize.height - windowBounds.height) < 1,
           cached.detailSize.width > 0,
           cached.detailSize.height > 0 {
            containerSize = cached.detailSize
            wideContainerHeight = cached.detailSize.height
        } else {
            containerSize = windowBounds.size
            wideContainerHeight = windowBounds.height
        }
    }

    var containerWidth: CGFloat { containerSize.width }
    var restingHeight: CGFloat { containerSize.height }

    @MainActor
    var pageWidth: CGFloat {
        containerWidth > 0 ? containerWidth : WindowMetricsFallback.currentWidth
    }

    @MainActor
    func isWideLayout(isRegularWidth: Bool) -> Bool {
        DetailSplitPolicy.usesSplit(
            isRegularWidth: isRegularWidth,
            containerSize: containerSize
        )
    }

    @MainActor
    var usesCompactPhoneActions: Bool {
        guard containerSize.width.isFinite, containerSize.height.isFinite,
              containerSize.width > 0, containerSize.height > 0 else {
            let fallback = WindowMetricsFallback.currentSize
            return DeviceCapability.usesCompactPortraitVideoFraming && fallback.height >= fallback.width
        }
        return DeviceCapability.usesCompactPortraitVideoFraming && containerSize.height >= containerSize.width
    }

    @MainActor
    mutating func update(
        size: CGSize,
        isRegularWidth: Bool,
        divided: Bool = false
    ) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        if containerSize != size {
            containerSize = size
        }
        if UIApplication.shared.applicationState == .active {
            let windowSize = WindowMetricsFallback.currentSize
            if windowSize.width > 0, windowSize.height > 0 {
                Self.lastMeasuredSizeForWindow = (windowSize: windowSize, detailSize: size)
            }
        }
        let wide = (divided && isRegularWidth) || DetailSplitPolicy.usesSplit(
            isRegularWidth: isRegularWidth,
            containerSize: size
        )
        if !wide, isKeyboardDocked {
            isKeyboardDocked = false
        }
        if wide, wideContainerHeight != size.height {
            wideContainerHeight = size.height
        }
    }

    mutating func updateKeyboardDocked(_ docked: Bool) {
        if isKeyboardDocked != docked {
            isKeyboardDocked = docked
        }
    }
}

struct PlayerDetailMeasurement: UIViewRepresentable {
    let fullscreen: Bool
    let active: Bool
    let publish: @MainActor (CGSize) -> Void
    let wide: Bool
    let publishDocked: @MainActor (Bool) -> Void

    struct Sample: Equatable {
        let size: CGSize
        let restingHeight: CGFloat?

        var keyboardDocked: Bool {
            guard let restingHeight, restingHeight.isFinite, restingHeight > 0 else { return false }
            return restingHeight - size.height > 40
        }
    }

    static func keyboardOverlap(in view: UIView) -> CGFloat {
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let keyboard = view.keyboardLayoutGuide.layoutFrame
        guard !safe.isEmpty, !keyboard.isEmpty else { return 0 }
        return safe.intersection(keyboard).height
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.bind(self)
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView {
        private var input: PlayerDetailMeasurement?
        private var delivered: Sample?
        private var pending: Task<Void, Never>?

        func bind(_ next: PlayerDetailMeasurement) {
            input = next
            if !next.active || (next.fullscreen && DeviceCapability.supportsOrientationLock) {
                delivered = nil
                pending?.cancel()
                pending = nil
                return
            }
            schedule()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pending?.cancel()
            pending = nil
            let center = NotificationCenter.default
            center.removeObserver(self)
            delivered = nil
            if let scene = window?.windowScene {
                center.addObserver(self, selector: #selector(refreshMeasurement(_:)), name: UIScene.didActivateNotification,
                                   object: scene)
                center.addObserver(self, selector: #selector(refreshMeasurement(_:)),
                                   name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
                schedule()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            schedule()
        }

        @objc private func refreshMeasurement(_ notification: Notification) {
            schedule()
        }

        private func schedule() {
            guard pending == nil, window != nil, let current = input, current.active,
                  !current.fullscreen || !DeviceCapability.supportsOrientationLock else { return }
            pending = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self else { return }
                pending = nil
                guard let input, input.active, window?.windowScene?.activationState == .foregroundActive,
                      !input.fullscreen || !DeviceCapability.supportsOrientationLock,
                      bounds.width.isFinite, bounds.height.isFinite,
                      bounds.width > 0, bounds.height > 0 else { return }
                let overlap = input.wide ? PlayerDetailMeasurement.keyboardOverlap(in: self) : 0
                let sample = Sample(size: bounds.size, restingHeight: bounds.height + overlap)
                guard delivered != sample else { return }
                let previous = delivered
                delivered = sample
                if previous?.size != sample.size { input.publish(sample.size) }
                if previous?.keyboardDocked != sample.keyboardDocked {
                    input.publishDocked(sample.keyboardDocked)
                }
            }
        }

        func detach() {
            pending?.cancel()
            pending = nil
            input = nil
            delivered = nil
            NotificationCenter.default.removeObserver(self)
        }
    }
}

struct PlayerDetailInlineNavigationOverlay {
    let player: PlayerViewModel
    let isActiveRoute: Bool
    let hasInlineExitChrome: @MainActor () -> Bool
    var scrimWidth: CGFloat?
    var scrimHeight: CGFloat?
    var cornerRadius: CGFloat = 0
    let actions: PlayerPageNavigationActions
}

final class PlayerDetailNavigationView: UIView {
    private typealias Buttons = PlayerPageNavigationButtons
    let row = PlayerChromeButtonRow()
    let feather = CAGradientLayer()
    private var featherWidth: CGFloat?
    private var featherHeight: CGFloat = 0
    private var input: PlayerDetailInlineNavigationOverlay?
    private var revision = 0

    func bind(_ next: PlayerDetailInlineNavigationOverlay) {
        guard next.isActiveRoute else { detach(); return }
        input = next
        refresh()
    }

    private func refresh() {
        guard let input else { return }
        revision &+= 1
        let token = revision
        let state = withObservationTracking {
            if input.player.isFullscreenPresentationActive { return (true, false, false) }
            let controls = input.player.showControls || input.player.playbackEnded
            return (false, controls || !input.hasInlineExitChrome(), controls)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.revision == token else { return }
                self.refresh()
            }
        }
        let (fullscreen, visible, controls) = state
        let previousSize = measuredSize(proposedWidth: bounds.width)
        let previouslyCapped = feather.isHidden
        isHidden = fullscreen
        if fullscreen {
            row.reset()
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        } else {
            configure(actions: input.actions, visible: visible, width: input.scrimWidth,
                      height: controls ? nil : (input.scrimHeight ?? 76), radius: input.cornerRadius)
        }
        if previousSize != measuredSize(proposedWidth: bounds.width) || previouslyCapped != feather.isHidden {
            invalidateIntrinsicContentSize()
        }
    }

    func measuredSize(proposedWidth: CGFloat?) -> CGSize {
        guard !isHidden else { return .zero }
        return Self.size(proposedWidth: proposedWidth, width: featherWidth,
                         height: feather.isHidden ? nil : featherHeight)
    }

    override var intrinsicContentSize: CGSize { measuredSize(proposedWidth: nil) }

    func detach() {
        guard input != nil || !isHidden else { return }
        revision &+= 1
        input = nil
        row.reset()
        isHidden = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        invalidateIntrinsicContentSize()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        feather.colors = [UIColor.black.withAlphaComponent(0.42).cgColor, UIColor.clear.cgColor]
        feather.cornerCurve = .continuous
        feather.masksToBounds = true
        layer.addSublayer(feather)
        addSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func cappedHeight(_ height: CGFloat?) -> CGFloat {
        min(max(height ?? 0, 0), 76)
    }

    static func size(proposedWidth: CGFloat?, width: CGFloat?, height: CGFloat?) -> CGSize {
        let minimum = Buttons.slotWidth + 2 * Buttons.inlineHorizontalPadding
        let available = width ?? proposedWidth ?? minimum
        return CGSize(width: height == nil || !available.isFinite ? minimum : max(minimum, available),
                      height: max(Buttons.topPadding + Buttons.buttonSize, cappedHeight(height)))
    }

    func configure(actions: PlayerPageNavigationActions, visible: Bool,
                   width: CGFloat?, height: CGFloat?, radius: CGFloat) {
        row.configure(leading: Buttons.items(actions), trailing: [], spacing: Buttons.spacing)
        featherWidth = width
        featherHeight = Self.cappedHeight(height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feather.cornerRadius = radius
        feather.isHidden = height == nil
        CATransaction.commit()
        setNeedsLayout()
        isUserInteractionEnabled = visible
        accessibilityElementsHidden = !visible
        let target: CGFloat = visible ? 1 : 0
        guard alpha != target else { return }
        UIView.animate(withDuration: window == nil ? 0 : 0.18, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = target
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The player stage already positions this overlay relative to the safe area.
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inset = Buttons.inlineHorizontalPadding
        row.frame = CGRect(x: rtl ? bounds.width - inset - Buttons.slotWidth : inset,
                           y: Buttons.topPadding, width: Buttons.slotWidth, height: Buttons.buttonSize)
        let width = max(0, featherWidth ?? bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feather.frame = CGRect(x: rtl ? bounds.width - width : 0, y: 0, width: width, height: featherHeight)
        CATransaction.commit()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

extension PlayerFullscreenHostCoordinator {
    private var detailCommands: PlayerKeyboardCommandsViewController? {
        children.compactMap { $0 as? PlayerKeyboardCommandsViewController }.first
    }

    func bindDetailCommands(presentation: PlayerScreenPresentationContext, navigation: AppCoordinator,
                            fullscreen: Bool, presentationActive: Bool, actions: PlayerPageNavigationActions?) {
        let active = fullscreen || presentationActive
        update(context: presentation)
        if let commands = detailCommands {
            commands.update(context: presentation, coordinator: navigation,
                isFullscreenPresentationActive: active, pageNavigationActions: actions)
        } else {
            let commands = PlayerKeyboardCommandsViewController(scope: .inline, context: presentation,
                coordinator: navigation, isFullscreenPresentationActive: active, pageNavigationActions: actions)
            addChild(commands)
            view.addSubview(commands.view)
            commands.didMove(toParent: self)
        }
        reconcile()
    }

    func unbindDetailCommands() {
        guard let commands = detailCommands else { return }
        commands.willMove(toParent: nil)
        commands.viewIfLoaded?.removeFromSuperview()
        commands.removeFromParent()
    }
}

@MainActor
final class PlayerDetailChromeController: UIViewController {
    struct State {
        let presentation: PlayerScreenPresentationContext
        let navigation: AppCoordinator
        let sceneID: UUID?
        var liveRoom: LiveRoomViewModel? = nil
        let fullscreen: Bool
        let presentationActive: Bool
        var actions: PlayerPageNavigationActions? = nil
    }

    private var host: PlayerFullscreenHostCoordinator?
    private var commandHostKey: PlayerScreenHostKey?
    private weak var navigation: AppCoordinator?
    private weak var room: LiveRoomViewModel?

    override func loadView() {
        let anchor = UIView(frame: .zero)
        anchor.isUserInteractionEnabled = false
        anchor.accessibilityElementsHidden = true
        view = anchor
    }

    func attach(to page: UIViewController) {
        guard parent !== page else { return }
        if parent != nil { detach() }
        page.loadViewIfNeeded()
        page.addChild(self)
        view.frame = page.view.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        page.view.addSubview(view)
        didMove(toParent: page)
    }

    func update(_ state: State) {
        loadViewIfNeeded()
        let presentation = state.presentation
        if host?.sceneID != state.sceneID || navigation !== state.navigation || room !== state.liveRoom {
            removeHost()
        }
        if host == nil {
            let next = PlayerFullscreenHostCoordinator(context: presentation, navigation: state.navigation,
                                                        liveRoom: state.liveRoom, sceneID: state.sceneID)
            navigation = state.navigation
            room = state.liveRoom
            host = next
            addChild(next)
            view.addSubview(next.view)
            next.view.frame = view.bounds
            next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            next.didMove(toParent: self)
        }
        // A pending key hold belongs to the original screen and playback lease.
        if let commandHostKey, commandHostKey != presentation.hostKey {
            host?.unbindDetailCommands()
        }
        commandHostKey = presentation.hostKey
        host?.bindDetailCommands(presentation: presentation, navigation: state.navigation,
                                 fullscreen: state.fullscreen, presentationActive: state.presentationActive,
                                 actions: state.actions)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        host?.view.frame = view.bounds
    }

    fileprivate func removeHost() {
        guard let host else { return }
        self.host = nil
        commandHostKey = nil
        navigation = nil
        room = nil
        host.unbindDetailCommands()
        // didMove(toParent: nil) tears down the presentation and hands back the surface.
        host.willMove(toParent: nil)
        host.viewIfLoaded?.removeFromSuperview()
        host.removeFromParent()
    }

    func detach() {
        removeHost()
        guard parent != nil else { return }
        willMove(toParent: nil)
        viewIfLoaded?.removeFromSuperview()
        removeFromParent()
    }

}
