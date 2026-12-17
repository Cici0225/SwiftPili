import UIKit

@MainActor
private final class MainTurnWork {
    let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }
}

@MainActor
func scheduleMainRunloopTurn(_ work: @escaping @MainActor () -> Void) {
    let boxed = MainTurnWork(work)
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            boxed.run()
        }
    }
}

@MainActor
final class CommentComposerDockView: UIView {
    static var bezelAwareHorizontalPadding: CGFloat { 20 }
    static var bezelAwareBottomFloor: CGFloat { 14 }
    static var bezelAwareRestingExtraSpacing: CGFloat { 6 }

    static func resolvedBottomPadding(
        ignoresContainerBottomSafeArea: Bool,
        physicalBottomSafeArea: CGFloat,
        keyboardEffectiveBottomInset: CGFloat
    ) -> CGFloat {
        guard ignoresContainerBottomSafeArea else {
            return IPadKeyboardComposerLayout.keyboardBottomSpacing
        }
        let physical = max(0, physicalBottomSafeArea)
        if keyboardEffectiveBottomInset > physical + 1 {
            return IPadKeyboardComposerLayout.keyboardBottomSpacing
        }
        return max(physical, bezelAwareBottomFloor) + bezelAwareRestingExtraSpacing
    }

    static let diameter: CGFloat = 48
    static var radius: CGFloat { diameter * 0.5 }
    private let anchor = CommentKeyboardAccessoryPresenter.AnchorView(dockSlot: CommentComposerDockSlot())
    private let launcher = LauncherView()
    private(set) var panel = CommentComposerPanelView()
    private var source: CommentComposerUploadOwner.SourceIdentity?
    private var session: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(anchor)
        addSubview(launcher)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ config: CommentComposerPanelConfiguration, source: CommentComposerUploadOwner.SourceIdentity?,
               session: UUID, expanded: Bool, horizontal: CGFloat,
               style: UIUserInterfaceStyle, animated: Bool, onExpand: @escaping () -> Void) {
        let replacing = self.session != nil && (session != self.session || source != self.source)
        if replacing {
            panel.tearDown()
            panel = CommentComposerPanelView()
            launcher.cancelTracking()
        }
        let animate = animated && window != nil && self.session != nil && !replacing
        self.source = source
        self.session = session
        anchor.preferredInterfaceStyle = style
        panel.dockSlot = anchor.dockSlot
        panel.apply(config)
        anchor.dockSlot.attach(panel)
        anchor.update(isPresented: expanded, maxWidth: ReadableWidth.feed)

        let visible = !expanded
        let hasDraft = config.replyBanner != nil || !config.pictures.isEmpty
            || !config.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        launcher.update(hasDraft: hasDraft, horizontalPadding: horizontal,
                        reduceTransparency: config.reduceTransparency, action: visible ? onExpand : nil)
        launcher.isUserInteractionEnabled = visible
        launcher.accessibilityElementsHidden = !visible
        let alpha: CGFloat = visible ? 1 : 0
        if animate && launcher.alpha != alpha {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.launcher.alpha = alpha
            }
        } else if !animate {
            launcher.layer.removeAllAnimations()
            launcher.alpha = alpha
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        anchor.frame = bounds
        launcher.frame = bounds
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        launcher.isUserInteractionEnabled && launcher.point(inside: point, with: event)
    }

    func tearDown() {
        launcher.cancelTracking()
        launcher.isUserInteractionEnabled = false
        panel.tearDown()
        anchor.tearDown()
    }

    @MainActor
    final class LauncherView: UIView {
        private let surfaceView = UIVisualEffectView()
        private let button = UIButton(type: .system)
        private let draftDot = UIView()
        private var action: (() -> Void)?
        private var appliedReduceTransparency: Bool?
        private var horizontalPadding: CGFloat = AppSpacing.l

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear

            surfaceView.isUserInteractionEnabled = false
            surfaceView.layer.cornerCurve = .continuous

            let symbolConfig = UIImage.SymbolConfiguration(textStyle: .callout, scale: .large)
            button.tintColor = .label
            button.setImage(UIImage(systemName: "square.and.pencil", withConfiguration: symbolConfig), for: .normal)
            button.addAction(UIAction { [weak self] _ in self?.action?() }, for: .touchUpInside)

            draftDot.backgroundColor = .biliAccent
            draftDot.layer.cornerRadius = 4.5
            draftDot.layer.borderWidth = 1.5
            draftDot.isUserInteractionEnabled = false
            draftDot.isHidden = true

            addSubview(surfaceView)
            addSubview(button)
            addSubview(draftDot)

            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.draftDot.layer.borderColor = UIColor.systemBackground
                    .resolvedColor(with: self.traitCollection).cgColor
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func cancelTracking() {
            action = nil
            button.cancelTracking(with: nil)
        }

        func update(
            hasDraft: Bool,
            horizontalPadding: CGFloat,
            reduceTransparency: Bool,
            action: (() -> Void)?
        ) {
            self.horizontalPadding = horizontalPadding
            self.action = action

            if appliedReduceTransparency != reduceTransparency {
                appliedReduceTransparency = reduceTransparency
                applySurfaceStyle(reduceTransparency: reduceTransparency)
            }

            draftDot.isHidden = !hasDraft
            draftDot.backgroundColor = .biliAccent
            button.accessibilityLabel = hasDraft
                ? String(localized: "Continue editing comment draft")
                : String(localized: "Write a comment")
            setNeedsLayout()
        }

        private func applySurfaceStyle(reduceTransparency: Bool) {
            if reduceTransparency {
                surfaceView.effect = nil
                surfaceView.backgroundColor = .secondarySystemBackground
                surfaceView.layer.cornerRadius = CommentComposerDockView.radius
                surfaceView.clipsToBounds = true
                layer.shadowOpacity = 0
            } else if #available(iOS 26.0, *) {
                let glass = UIGlassEffect(style: .regular)
                glass.isInteractive = true
                surfaceView.backgroundColor = .clear
                surfaceView.clipsToBounds = false
                surfaceView.cornerConfiguration = .capsule()
                surfaceView.effect = glass
                layer.shadowOpacity = 0
            } else {
                surfaceView.backgroundColor = .clear
                surfaceView.effect = UIBlurEffect(style: .systemMaterial)
                surfaceView.layer.cornerRadius = CommentComposerDockView.radius
                surfaceView.clipsToBounds = true
                layer.shadowColor = UIColor.black.cgColor
                layer.shadowOpacity = 0.14
                layer.shadowRadius = 12
                layer.shadowOffset = CGSize(width: 0, height: 4)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let side = CommentComposerDockView.diameter
            let x = effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? horizontalPadding
                : bounds.width - horizontalPadding - side
            let frame = CGRect(x: x, y: 0, width: side, height: side)
            button.frame = frame
            surfaceView.frame = frame
            draftDot.frame = CGRect(x: frame.maxX - 12, y: frame.minY + 3, width: 9, height: 9)
            draftDot.layer.borderColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                draftDot.layer.borderColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
            }
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            button.frame.contains(point)
        }
    }
}
