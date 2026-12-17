import Observation
import UIKit

final class OfflineNavigationView: UIView {
    let row = PlayerChromeButtonRow(frame: .zero)
    private let feather = CAGradientLayer()
    private var visible: Bool?
    private weak var session: OfflinePlayerSession?
    private var revision = 0
    private var radius: CGFloat = 0
    private var subscribed = false

    func bind(_ next: OfflinePlayerSession, radius: CGFloat) {
        guard session !== next || self.radius != radius || !subscribed else { return }
        session = next
        self.radius = radius
        observeNavigation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        observeNavigation()
    }

    func detach() {
        session = nil
        subscribed = false
        observeNavigation()
    }

    private func observeNavigation() {
        guard session?.departing != true else {
            subscribed = false
            return
        }
        subscribed = true
        revision &+= 1
        let token = revision
        let state: (Bool, Bool)? = withObservationTracking {
            guard window != nil, let session, session.isActiveOfflineRoute,
                  session.stage == .inline, !session.player.isFullscreenPresentationActive else { return nil }
            return (session.hasInlineExitChrome, session.player.showControls || session.player.playbackEnded)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.revision == token else { return }
                self.observeNavigation()
            }
        }
        guard let session, let state else {
            isHidden = true
            visible = nil
            layer.removeAnimation(forKey: "opacity")
            row.reset()
            return
        }
        isHidden = false
        update(hasExitChrome: state.0, controlsVisible: state.1, cornerRadius: radius,
               actions: session.playerPageNavigation)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        feather.colors = [UIColor.black.withAlphaComponent(0.42).cgColor, UIColor.clear.cgColor]
        feather.cornerCurve = .continuous
        feather.masksToBounds = true
        layer.addSublayer(feather)
        addSubview(row)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inset = PlayerPageNavigationButtons.inlineHorizontalPadding
        let width = PlayerPageNavigationButtons.slotWidth
        row.frame = CGRect(x: rtl ? bounds.maxX - inset - width : bounds.minX + inset,
                           y: bounds.minY + PlayerPageNavigationButtons.topPadding,
                           width: width, height: PlayerPageNavigationButtons.buttonSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feather.frame = CGRect(origin: bounds.origin, size: CGSize(width: bounds.width, height: min(76, bounds.height)))
        CATransaction.commit()
    }

    func update(hasExitChrome: Bool, controlsVisible: Bool, cornerRadius: CGFloat,
                actions: PlayerPageNavigationActions) {
        row.configure(leading: PlayerPageNavigationButtons.items(actions), trailing: [],
                      spacing: PlayerPageNavigationButtons.spacing)
        let show = !hasExitChrome || controlsVisible
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feather.isHidden = controlsVisible
        feather.cornerRadius = cornerRadius
        CATransaction.commit()
        guard show != visible else { return }
        let animate = visible != nil && window != nil
        visible = show
        isUserInteractionEnabled = show
        accessibilityElementsHidden = !show
        UIView.animate(withDuration: animate ? 0.18 : 0, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = show ? 1 : 0
        }
    }
}
