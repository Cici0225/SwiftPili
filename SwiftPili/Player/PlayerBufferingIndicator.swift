import Foundation
import Observation
import UIKit

struct PlayerBufferingPresentationPolicy: Sendable {
    static let centerSpinnerDelay: TimeInterval = 0.18
    static let minimumVisibleDuration: TimeInterval = 0.30
    static let thumbSpeedCollapseDelay: TimeInterval = 0.45
    static let fullscreenLongStallCornerDelay: TimeInterval = 1.0

    static func shouldShowFullscreenCornerStallBadge(
        isFullscreen: Bool,
        isPortraitImmersive: Bool,
        loadingDisplayMode: PlayerLoadingDisplayMode,
        controlsOrSeekVisible: Bool,
        isSuppressed: Bool
    ) -> Bool {
        isFullscreen
            && !isPortraitImmersive
            && loadingDisplayMode == .seekBarCapsule
            && !controlsOrSeekVisible
            && !isSuppressed
    }

    static func shouldSuppressCenterSpinner(
        isSeeking: Bool,
        isSwipeSeeking: Bool,
        isDraggingHairlineBar: Bool,
        isVerticalAdjusting: Bool,
        hasDanmakuPopover: Bool,
        isPlaybackUnavailable: Bool,
        isPlaybackEnded: Bool
    ) -> Bool {
        isSeeking
            || isSwipeSeeking
            || isDraggingHairlineBar
            || isVerticalAdjusting
            || hasDanmakuPopover
            || isPlaybackUnavailable
            || isPlaybackEnded
    }

    static func formattedNetworkSpeed(
        _ bytesPerSecond: Double,
        mode: PlayerMode
    ) -> String? {
        guard mode != .offline else { return nil }
        guard bytesPerSecond.isFinite, bytesPerSecond >= 1 else {
            return "0 KB/s"
        }
        if bytesPerSecond >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_048_576)
        }
        if bytesPerSecond >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSecond / 1024)
        }
        return String(format: "%.0f B/s", bytesPerSecond)
    }

    static func shouldSuppressCenterOverlay(
        isSuppressed: Bool,
        compact: Bool,
        loadingDisplayMode: PlayerLoadingDisplayMode
    ) -> Bool {
        isSuppressed || (!compact && loadingDisplayMode == .seekBarCapsule)
    }

    static func formattedActiveThumbSpeed(
        _ bytesPerSecond: Double,
        mode: PlayerMode
    ) -> String? {
        guard mode != .offline,
              bytesPerSecond.isFinite,
              bytesPerSecond >= 1024 else {
            return nil
        }
        if bytesPerSecond >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_048_576)
        }
        return String(format: "%.0f KB/s", bytesPerSecond / 1024)
    }
}

@MainActor
final class PlayerStageLoadingView: UIView {
    private let indicator = PlayerBufferingView(frame: .zero)
    private weak var player: PlayerViewModel?
    private var buffering = false
    private var suppressed = false
    private var reports = false
    private var reduceMotion = false
    private var speed: String?
    private var observationID: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(indicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func bind(player: PlayerViewModel, isBuffering: Bool, isSuppressed: Bool,
              reportsCenterVisibility: Bool, showNetworkSpeed: Bool, reduceMotion: Bool) {
        if self.player !== player { detach() }
        self.player = player
        buffering = isBuffering
        suppressed = PlayerBufferingPresentationPolicy.shouldSuppressCenterOverlay(
            isSuppressed: isSuppressed, compact: false,
            loadingDisplayMode: showNetworkSpeed ? .seekBarCapsule : .centerOverlay)
        reports = reportsCenterVisibility
        self.reduceMotion = reduceMotion
        refresh()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            observationID = nil
            speed = nil
            indicator.reset()
        } else {
            refresh()
        }
    }

    private func refresh() {
        guard let player, window != nil else { return }
        if buffering && !suppressed && player.mode != .offline {
            if observationID == nil {
                let id = UUID()
                observationID = id
                let bytes = withObservationTracking {
                    player.stats.networkSpeed
                } onChange: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.observationID == id else { return }
                        self.observationID = nil
                        self.refresh()
                    }
                }
                speed = PlayerBufferingPresentationPolicy.formattedNetworkSpeed(bytes, mode: player.mode)
            }
        } else {
            observationID = nil
            // Keep the capsule width stable during the minimum visible interval.
            if suppressed || player.mode == .offline || !indicator.isPresented { speed = nil }
        }
        indicator.configure(style: .center, buffering: buffering, suppressed: suppressed,
                            speed: speed, reports: reports, reduceMotion: reduceMotion, accent: .biliAccent)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        indicator.bounds.size = indicator.sizeThatFits(bounds.size)
        indicator.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func detach() {
        observationID = nil
        player = nil
        speed = nil
        indicator.reset()
    }
}

@MainActor
final class PlayerBufferingView: UIView {
    enum Style { case center, mini, corner }

    private let overlayID = UUID()
    private let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let ring = UIView()
    private let track = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private let arc = CAShapeLayer()
    private let label = PlayerHUDCapsule.label(.caption1, digits: true, alpha: 0.94)
    private var style = Style.center
    private var buffering = false
    private var suppressed = false
    private var reports = false
    private var reported = false
    private var reduceMotion = false
    private var presentedAt: ContinuousClock.Instant?
    private var pending: Task<Void, Never>?
    var isPresented: Bool { presentedAt != nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        material.clipsToBounds = true
        material.layer.cornerCurve = .continuous
        material.alpha = 0
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        applyStyle()
        addSubview(material)
        material.contentView.addSubview(ring)
        material.contentView.addSubview(label)
        track.strokeColor = UIColor.white.withAlphaComponent(0.14).cgColor
        track.fillColor = nil
        arc.strokeColor = UIColor.white.cgColor
        arc.fillColor = nil
        arc.lineCap = .round
        arc.strokeStart = 0.08
        arc.strokeEnd = 0.83
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.locations = [0, 0.08, 0.48, 0.76, 0.83, 0.92, 0.98]
        gradient.mask = arc
        ring.layer.addSublayer(track)
        ring.layer.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(style: Style, buffering: Bool, suppressed: Bool, speed: String?,
                   reports: Bool, reduceMotion: Bool, accent: UIColor) {
        let changed = self.style != style || self.buffering != buffering || self.suppressed != suppressed
        if self.style != style {
            stop()
            self.style = style
            applyStyle()
        }
        self.buffering = buffering
        self.suppressed = suppressed
        self.reports = reports && style != .corner
        self.reduceMotion = reduceMotion
        let visibleSpeed = style == .mini ? nil : speed
        label.text = visibleSpeed
        label.isHidden = visibleSpeed == nil
        let base = String(localized: "Buffering")
        accessibilityLabel = visibleSpeed.map { "\(base), \($0)" } ?? base
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let clear = UIColor.clear.cgColor, white = UIColor.white.cgColor
        gradient.colors = [clear, clear, accent.withAlphaComponent(0.85).cgColor, accent.cgColor, white, white, clear]
        CATransaction.commit()
        if changed { reconcile() }
        updateReporting()
        updateRotation()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func applyStyle() {
        let corner = style == .corner
        material.layer.borderColor = UIColor.white.withAlphaComponent(corner ? 0.22 : 0.16).cgColor
        material.layer.borderWidth = corner ? 0.5 : 0.75
        material.contentView.backgroundColor = .black.withAlphaComponent(corner ? 0.32 : 0.36)
        layer.shadowOffset = CGSize(width: 0, height: corner ? 3 : 4)
        layer.shadowRadius = corner ? 8 : 12
        label.adjustsFontForContentSizeCategory = !corner
        label.font = corner ? .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
                            : PlayerHUDCapsule.font(.caption1, digits: true)
        label.textColor = .white.withAlphaComponent(corner ? 0.95 : 0.94)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { reconcile() }
    }

    func reset() {
        buffering = false
        reports = false
        stop()
    }

    private func stop() {
        pending?.cancel()
        pending = nil
        presentedAt = nil
        isAccessibilityElement = false
        material.layer.removeAllAnimations()
        material.alpha = 0
        material.transform = .identity
        updateRotation()
        updateReporting()
    }

    private func reconcile() {
        pending?.cancel()
        pending = nil
        guard window != nil, !suppressed else { stop(); return }
        guard buffering != isPresented else { return }
        let delay: TimeInterval
        if buffering {
            delay = style == .corner ? PlayerBufferingPresentationPolicy.fullscreenLongStallCornerDelay
                                     : PlayerBufferingPresentationPolicy.centerSpinnerDelay
        } else if let presentedAt, style != .corner {
            let elapsed = presentedAt.duration(to: .now).components
            delay = PlayerBufferingPresentationPolicy.minimumVisibleDuration
                - Double(elapsed.seconds) - Double(elapsed.attoseconds) * 1e-18
        } else {
            delay = 0
        }
        pending = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self, self.window != nil, !self.suppressed else { return }
            self.pending = nil
            self.setPresented(self.buffering)
        }
    }

    private func setPresented(_ visible: Bool) {
        presentedAt = visible ? .now : nil
        isAccessibilityElement = visible
        updateReporting()
        updateRotation()
        let cornerScale = Self.cornerTransition(size: bounds.size,
            rtl: effectiveUserInterfaceLayoutDirection == .rightToLeft)
        if visible && !reduceMotion {
            material.transform = style == .corner ? cornerScale : CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
        UIView.animate(withDuration: reduceMotion ? 0 : (visible ? 0.28 : 0.18), delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.material.alpha = visible ? 1 : 0
            self.material.transform = self.style == .corner && !visible && !self.reduceMotion ? cornerScale : .identity
        }
    }

    static func cornerTransition(size: CGSize, rtl: Bool) -> CGAffineTransform {
        // UIView transforms use the center; offset it to keep the bottom leading corner fixed.
        let scale: CGFloat = 0.94
        let delta = (1 - scale) / 2
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                 tx: (rtl ? 1 : -1) * size.width * delta, ty: size.height * delta)
    }

    private func updateReporting() {
        let next = reports && isPresented
        guard next != reported else { return }
        reported = next
        // Defer model mutations out of SwiftUI's representable update and teardown passes.
        Task { @MainActor [weak self, overlayID] in
            if self?.reported == true {
                PlayerViewModel.shared.setCenterBufferingOverlayPresented(true, id: overlayID)
            } else {
                PlayerViewModel.existingShared?.setCenterBufferingOverlayPresented(false, id: overlayID)
            }
        }
    }

    private func updateRotation() {
        guard isPresented, !reduceMotion, window != nil else {
            gradient.removeAnimation(forKey: "spin")
            return
        }
        guard gradient.animation(forKey: "spin") == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = 0.92
        spin.repeatCount = .infinity
        gradient.add(spin, forKey: "spin")
    }

    private var diameter: CGFloat { style == .corner ? 28 : style == .mini ? 30 : 44 }
    private var ringSize: CGFloat { style == .corner ? 14 : style == .mini ? 16 : label.isHidden ? 22 : 20 }
    private var gap: CGFloat { style == .corner ? 7 : 8 }
    private var inset: CGFloat { style == .corner ? 11 : 14 }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let minimum = style == .corner ? inset * 2 + ringSize : diameter
        let width = label.isHidden ? minimum : inset * 2 + ringSize + gap + ceil(label.intrinsicContentSize.width)
        return CGSize(width: min(size.width, width), height: diameter)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        material.bounds = bounds
        material.center = CGPoint(x: bounds.midX, y: bounds.midY)
        material.layer.cornerRadius = bounds.height / 2
        let side = ringSize
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let leading = rtl ? bounds.width - inset - side : inset
        ring.frame = CGRect(x: label.isHidden ? (bounds.width - side) / 2 : leading,
                            y: (bounds.height - side) / 2, width: side, height: side)
        label.frame = CGRect(x: rtl ? inset : inset + side + gap, y: 0,
                             width: max(0, bounds.width - inset * 2 - side - gap), height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let line: CGFloat = style == .corner ? 2 : style == .mini ? 2.2 : 2.8
        // SwiftUI's Circle.stroke straddles the specified diameter, unlike strokeBorder.
        let strokeBounds = ring.bounds.insetBy(dx: -line / 2, dy: -line / 2)
        let center = CGPoint(x: strokeBounds.width / 2, y: strokeBounds.height / 2)
        let path = UIBezierPath(arcCenter: center, radius: side / 2,
                                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        gradient.frame = strokeBounds
        track.frame = strokeBounds
        arc.frame = gradient.bounds
        for shape in [track, arc] {
            shape.lineWidth = line
            shape.path = path
        }
        CATransaction.commit()
    }
}
