import Observation
import UIKit

@MainActor
final class DanmakuPopoverGlass: UIVisualEffectView {
    private let interactive: Bool
    private var reduced: Bool?

    init(interactive: Bool) {
        self.interactive = interactive
        super.init(effect: nil)
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(reduceTransparency: Bool) {
        guard reduced != reduceTransparency else { return }
        reduced = reduceTransparency
        backgroundColor = reduceTransparency ? .secondarySystemGroupedBackground : .clear
        layer.borderWidth = AppStroke.hairlineWidth
        if reduceTransparency {
            effect = nil
        } else if #available(iOS 26, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = interactive
            effect = glass
            layer.borderWidth = 0
            cornerConfiguration = interactive ? .corners(radius: .fixed(AppRadius.panel)) : .capsule()
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = interactive ? AppRadius.panel : bounds.height / 2
    }
}

@MainActor
final class DanmakuPopoverToast: UIView {
    private let glass = DanmakuPopoverGlass(interactive: false)
    private let icon = UIImageView()
    let label = PlayerHUDCapsule.label(.caption1)
    private lazy var stack = UIStackView(arrangedSubviews: [icon, label])

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        isUserInteractionEnabled = false
        stack.alignment = .center
        stack.spacing = 6
        icon.preferredSymbolConfiguration = .init(font: label.font)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(glass)
        addSubview(stack)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DanmakuPopoverToast, _) in
            view.icon.preferredSymbolConfiguration = .init(font: view.label.font)
            view.superview?.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(message: String, isError: Bool, accent: UIColor, reduceTransparency: Bool) {
        glass.configure(reduceTransparency: reduceTransparency)
        label.text = message
        icon.image = UIImage(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
        icon.tintColor = isError ? .systemOrange : accent
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fit = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: min(size.width, ceil(fit.width) + 24), height: ceil(fit.height) + 14)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        stack.frame = bounds.insetBy(dx: 12, dy: 7)
    }
}

struct DanmakuPopoverDisplay {
    var selection: DanmakuPopoverSelection?
    var message: String?
    var isError = false
    var chromeInsets = PlayerChromeInsets.zero
    var topSafeInset: CGFloat = 0
    var showsControls = false
    var isFullscreen = false
    var isPortraitImmersive = false

    func toastBottom(height: CGFloat) -> CGFloat {
        let bottom: CGFloat
        if isPortraitImmersive {
            bottom = chromeInsets.bottom + 94
        } else if showsControls {
            bottom = chromeInsets.bottom + (isFullscreen ? 88 : 58)
        } else {
            bottom = max(18, chromeInsets.bottom + 18)
        }
        return min(bottom, max(16, height * 0.42))
    }
}

@MainActor
private final class DanmakuPopoverScrim: UIView {
    var onDismiss: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black.withAlphaComponent(0.001)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = String(localized: "Dismiss danmaku actions")
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismiss)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func dismiss() { onDismiss?() }

    override func accessibilityActivate() -> Bool {
        guard !isHidden, let onDismiss else { return false }
        onDismiss()
        return true
    }
}

@MainActor
final class DanmakuPopoverView: UIView {
    let scrim: UIView
    let highlight = UIView()
    private(set) var card: DanmakuPopoverCard?
    private(set) var toast: DanmakuPopoverToast?
    private var display = DanmakuPopoverDisplay()
    var onAction: ((DanmakuPopoverAction) -> Void)?
    private var binding = 0
    private var render: ((Bool) -> Void)?

    func observeDisplay(animated: Bool, render: @escaping (Bool) -> Void) {
        binding &+= 1
        self.render = render
        refresh(animated: animated)
    }

    private func refresh(animated: Bool) {
        let token = binding
        withObservationTracking {
            render?(animated)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.binding == token else { return }
                self.refresh(animated: true)
            }
        }
    }

    func detach() {
        binding &+= 1
        render = nil
        onAction = nil
        configure(DanmakuPopoverDisplay(), accent: .biliAccent, reduceTransparency: false,
                  reduceMotion: true, animated: false)
    }

    override init(frame: CGRect) {
        let scrim = DanmakuPopoverScrim()
        self.scrim = scrim
        super.init(frame: frame)
        isUserInteractionEnabled = false
        scrim.onDismiss = { [weak self] in self?.onAction?(.dismiss) }
        scrim.isHidden = true
        highlight.isUserInteractionEnabled = false
        highlight.layer.cornerCurve = .continuous
        highlight.layer.cornerRadius = 6
        highlight.layer.borderWidth = 1.5
        addSubview(scrim)
        addSubview(highlight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ next: DanmakuPopoverDisplay, accent: UIColor, reduceTransparency: Bool,
                   reduceMotion: Bool, animated: Bool) {
        display = next
        isUserInteractionEnabled = next.selection != nil
        scrim.isHidden = next.selection == nil
        highlight.isHidden = next.selection == nil
        let scale: CGFloat = reduceMotion ? 1 : 0.94
        if let selection = next.selection {
            highlight.backgroundColor = accent.withAlphaComponent(0.14)
            highlight.layer.borderColor = accent.withAlphaComponent(0.85).cgColor
            let view = card ?? DanmakuPopoverCard()
            view.configure(selection, accent: accent, reduceTransparency: reduceTransparency)
            if card == nil {
                card = view
                view.onAction = { [weak self] in self?.onAction?($0) }
                insertSubview(view, aboveSubview: highlight)
                transition(view, appearing: true, scale: scale, animated: animated)
            }
        } else if let card {
            self.card = nil
            card.onAction = nil
            transition(card, appearing: false, scale: scale, animated: animated)
        }
        if let message = next.message {
            let view = toast ?? DanmakuPopoverToast()
            view.configure(message: message, isError: next.isError, accent: accent, reduceTransparency: reduceTransparency)
            if toast == nil {
                toast = view
                addSubview(view)
                transition(view, appearing: true, scale: 1, animated: animated)
            }
        } else if let toast {
            self.toast = nil
            transition(toast, appearing: false, scale: 1, animated: animated)
        }
        setNeedsLayout()
    }

    private func transition(_ view: UIView, appearing: Bool, scale: CGFloat, animated: Bool) {
        if !appearing {
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }
        guard animated, window != nil else {
            if !appearing { view.removeFromSuperview() }
            return
        }
        let small = CGAffineTransform(scaleX: scale, y: scale)
        if appearing {
            view.alpha = 0
            view.transform = small
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            view.alpha = appearing ? 1 : 0
            view.transform = appearing ? .identity : small
        } completion: { _ in
            if !appearing { view.removeFromSuperview() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrim.frame = bounds
        if let card, let selection = display.selection {
            let anchor = selection.bullet.anchorRectInOverlay.offsetBy(dx: 0, dy: max(0, display.topSafeInset))
            highlight.bounds.size = CGSize(width: max(20, anchor.width + 8), height: max(18, anchor.height + 6))
            highlight.center = CGPoint(x: anchor.midX, y: anchor.midY)
            let compact = bounds.height < 260
            let width = Self.cardWidth(viewportWidth: bounds.width, chromeInsets: display.chromeInsets)
            let size = card.fit(width: width, compact: compact)
            card.bounds.size = size
            card.center = Self.popoverCenter(
                anchorRectInStage: anchor, cardSize: CGSize(width: width, height: max(compact ? 84 : 92, size.height)),
                viewportSize: bounds.size, chromeInsets: display.chromeInsets, showsControls: display.showsControls,
                isFullscreen: display.isFullscreen, isPortraitImmersive: display.isPortraitImmersive
            )
        }
        if let toast {
            let size = toast.sizeThatFits(bounds.size)
            toast.frame = CGRect(x: bounds.midX - size.width / 2,
                                y: bounds.maxY - display.toastBottom(height: bounds.height) - size.height,
                                width: size.width, height: size.height)
        }
    }
}
