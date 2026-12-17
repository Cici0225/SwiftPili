import SwiftUI
import UIKit

// The scrub timeline shares its bottom clearance with the native controls.
struct PortraitChromeLayout {
    enum Mode { case standard, topOnly, pure }

    let insets: PlayerChromeInsets
    let mode: Mode
    let seekable: Bool
    let showsDock: Bool

    static let edge: CGFloat = 16
    static let buttonSize: CGFloat = 44
    static let buttonSpacing: CGFloat = 8
    static let railSpacing: CGFloat = 12

    var top: CGFloat { insets.top + 6 }
    func seekFrame(in bounds: CGRect) -> CGRect {
        let inset = PlayerPortraitChromePolicy.seekBarHorizontalInset
        let height = PlayerPortraitChromePolicy.seekBarHeight
        return CGRect(x: bounds.minX + inset, y: bounds.maxY - seekBottom - height,
                      width: max(0, bounds.width - 2 * inset), height: height)
    }
    var seekBottom: CGFloat {
        PlayerPortraitChromePolicy.seekBarBottom(bottomSafeArea: insets.bottom, showsDanmakuDock: showsDock)
    }
    var metadataBottom: CGFloat {
        // A seekable item keeps its slot even before its URL or duration is available.
        PlayerPortraitChromePolicy.metadataBottomClearance(
            bottomSafeArea: insets.bottom, showsDanmakuDock: showsDock, seekable: seekable
        )
    }
}

final class PortraitChromeLayoutView: UIView {
    var onWindowAttached: ((UIWindow) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let window { onWindowAttached?(window) }
    }

    struct Dock {
        let online: Bool
        let supportsToggle: Bool
        let enabled: Bool
        let loggedIn: Bool
        let draft: String?
        let onCompose: () -> Void
        let onToggle: () -> Void
    }

    struct Content {
        var insets: PlayerChromeInsets
        var mode: PortraitChromeLayout.Mode
        var seekable: Bool
        var interacting = false
        var composing = false
        var paused = false
        var pulse: PortraitDoubleTapPulse?
        var leading: [PlayerChromeItem] = []
        var trailing: [PlayerChromeItem] = []
        var metadata = PortraitMetadataView.Content()
        var rail: PortraitActionRailView.Content?
        var dock: Dock?

        var layout: PortraitChromeLayout {
            .init(insets: insets, mode: mode, seekable: seekable, showsDock: dock != nil)
        }
    }

    private let effects = PortraitChromeEffectsView()
    private let controls = UIView()
    private let notice = DanmakuNoticeHost()
    private var composer: FullscreenDanmakuInputView?
    private var seekBar: PortraitHairlineSeekBar?
    private var seekSource: PlayerBarScrub.Source?
    private let top = PlayerChromeButtonRow()
    private var moreMenu: PlayerMoreUIKitButton?
    private var morePanels: PlayerMorePanelController?
    private let metadata = PortraitMetadataView()
    private let rail = PortraitActionRailView()

    var visibleCoinButton: UIView? {
        let button = rail.coinButton
        guard let window, button.window === window, button.isDescendant(of: self) else { return nil }
        layoutIfNeeded()
        var ancestor: UIView? = button
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            ancestor = view.superview
        }
        guard !button.bounds.isEmpty, bounds.intersects(button.convert(button.bounds, to: self)),
              window.bounds.intersects(button.convert(button.bounds, to: window)) else { return nil }
        return button
    }

    private let dock = PortraitDanmakuDockView()
    private var layout: PortraitChromeLayout?
    var isPure: Bool { layout?.mode == .pure }
    private var composing = false
    private var expanded = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        addSubview(effects)
        addSubview(controls)
        addSubview(notice)
        for view in [metadata, rail, dock, top] { controls.addSubview(view) }
        controls.isHidden = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self]) {
            (view: PortraitChromeLayoutView, _) in view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === controls ? nil : hit
    }

    func setMoreMenu(_ menu: PlayerMoreControl?) {
        guard let menu else {
            moreMenu?.detachSession()
            moreMenu?.removeFromSuperview()
            moreMenu = nil
            morePanels = nil
            return
        }
        let button = moreMenu ?? PlayerMoreUIKitButton(triggerStyle: .portraitFeather)
        let panels = morePanels ?? PlayerMorePanelController()
        if moreMenu == nil {
            moreMenu = button
            morePanels = panels
            button.accessibilityIdentifier = "player.portrait.more"
            controls.addSubview(button)
            setNeedsLayout()
        }
        menu.bindNativeButton(button, panels: panels)
    }

    func configure(_ next: Content, reduceMotion: Bool) {
        let animated = layout != nil && window != nil && !reduceMotion
        let changesPureView = (layout?.mode == .pure) != (next.mode == .pure)
        let changesTitle = expanded != next.metadata.expanded
        let changesComposer = composing != next.composing
        layout = next.layout
        expanded = next.metadata.expanded
        composing = next.composing
        controls.isHidden = false
        effects.configure(insets: next.insets, gradients: next.mode == .standard, interacting: next.interacting,
                          paused: next.paused, pulse: next.pulse, reduceMotion: reduceMotion)

        if animated && changesPureView {
            // Cross-fade only the controls. The pause indicator and an in-flight burst stay live.
            UIView.transition(with: controls, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.updateControls(next, animated: false, changesComposer: false)
                self.layoutIfNeeded()
            }
        } else {
            updateControls(next, animated: animated, changesComposer: changesComposer)
            if animated && changesTitle && next.mode == .standard {
                UIView.animate(.snappy(duration: 0.22)) { self.layoutIfNeeded() }
            }
        }
    }

    private func updateControls(_ next: Content, animated: Bool, changesComposer: Bool) {
        top.configure(leading: next.leading, trailing: next.trailing, spacing: PortraitChromeLayout.buttonSpacing)
        let standard = next.mode == .standard
        metadata.isHidden = !standard
        metadata.configure(standard ? next.metadata : .init())
        if standard, let actions = next.rail {
            rail.isHidden = false
            if next.interacting && rail.isUserInteractionEnabled { rail.reset() }
            rail.configure(actions)
        } else {
            rail.reset()
            rail.isHidden = true
        }
        if standard, let data = next.dock {
            dock.isHidden = false
            dock.configure(online: data.online, supportsToggle: data.supportsToggle, enabled: data.enabled,
                           loggedIn: data.loggedIn, draft: data.draft, onCompose: data.onCompose, onToggle: data.onToggle)
        } else {
            dock.reset()
            dock.isHidden = true
        }

        let fade = CGFloat(PlayerPortraitChromePolicy.chromeOpacity(isInteracting: next.interacting))
        if let moreMenu {
            moreMenu.isHidden = next.mode == .pure
            setVisibility(moreMenu, opacity: fade, enabled: !moreMenu.isHidden && !next.interacting,
                          animation: animated ? .easeInOut(duration: 0.18) : nil)
        }
        let interaction: Animation? = animated ? .easeInOut(duration: 0.18) : nil
        let dockAnimation = animated && changesComposer ? KeyboardAnimation.current : interaction
        setVisibility(top, opacity: next.mode == .pure ? 1 : fade, enabled: next.mode == .pure || !next.interacting,
                      animation: interaction)
        for view in [metadata, rail] {
            setVisibility(view, opacity: fade, enabled: !view.isHidden && !next.interacting, animation: interaction)
        }
        setVisibility(dock, opacity: next.composing ? 0 : fade,
                      enabled: !dock.isHidden && !next.composing && !next.interacting, animation: dockAnimation)
        setNeedsLayout()
    }

    private func setVisibility(_ view: UIView, opacity: CGFloat, enabled: Bool, animation: Animation?) {
        view.isUserInteractionEnabled = enabled
        view.accessibilityElementsHidden = !enabled
        if let animation, !view.isHidden {
            guard view.alpha != opacity else { return }
            UIView.animate(animation) { view.alpha = opacity }
        } else {
            view.layer.removeAllAnimations()
            view.alpha = opacity
        }
    }

    func setSeekBar(visible: Bool, source: PlayerBarScrub.Source?, animated: Bool,
                    configure: (PortraitHairlineSeekBar) -> Void) {
        if let old = seekBar, !visible || seekSource != source {
            seekBar = nil
            seekSource = nil
            old.isUserInteractionEnabled = false
            old.reset()
            if animated && !visible {
                UIView.animate(withDuration: 0.2, animations: { old.alpha = 0 }) { _ in old.removeFromSuperview() }
            } else {
                old.removeFromSuperview()
            }
        }
        guard visible else { return }
        if let seekBar {
            configure(seekBar)
            return
        }
        let bar = PortraitHairlineSeekBar(frame: layout?.seekFrame(in: bounds) ?? .zero)
        seekBar = bar
        seekSource = source
        configure(bar)
        insertSubview(bar, aboveSubview: controls)
        if animated {
            bar.alpha = 0
            UIView.animate(withDuration: 0.2) { bar.alpha = 1 }
        }
    }

    func setComposer(visible: Bool, animated: Bool, configure: (FullscreenDanmakuInputView) -> Void) {
        guard visible else {
            guard let old = composer else { return }
            composer = nil
            old.tearDown()
            old.isUserInteractionEnabled = false
            if animated {
                UIView.animate(withDuration: KeyboardAnimation.currentDuration, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseOut]) {
                    old.alpha = 0
                } completion: { _ in old.removeFromSuperview() }
            } else {
                old.removeFromSuperview()
            }
            return
        }
        if let composer {
            configure(composer)
            return
        }
        let field = FullscreenDanmakuInputView(frame: bounds)
        composer = field
        configure(field)
        insertSubview(field, belowSubview: notice)
        if animated {
            field.alpha = 0
            UIView.animate(KeyboardAnimation.current) { field.alpha = 1 }
        }
    }

    func showNotice(_ value: DanmakuNotice?, expire: @escaping (DanmakuNotice) -> Void) {
        notice.show(value, onExpire: expire)
    }

    func reset() {
        setSeekBar(visible: false, source: nil, animated: false) { _ in }
        setComposer(visible: false, animated: false) { _ in }
        notice.reset()
        setMoreMenu(nil)
        controls.isHidden = true
        controls.layer.removeAllAnimations()
        layout = nil
        composing = false
        expanded = false
        top.reset()
        metadata.configure(.init())
        rail.reset()
        dock.reset()
        effects.configure(insets: .zero, gradients: false, interacting: false, paused: false, pulse: nil, reduceMotion: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout else { return }
        effects.frame = bounds
        controls.frame = bounds
        seekBar?.frame = layout.seekFrame(in: bounds)
        composer?.frame = bounds
        notice.frame = bounds
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let edge = PortraitChromeLayout.edge
        let width = max(0, bounds.width - 2 * edge)
        let menu = layout.mode == .pure ? 0 : PortraitChromeLayout.buttonSize + PortraitChromeLayout.buttonSpacing
        let side = PortraitChromeLayout.buttonSize
        moreMenu?.frame = CGRect(x: rtl ? edge : bounds.width - edge - side, y: layout.top,
                                 width: side, height: side)
        top.frame = CGRect(x: edge + (rtl ? menu : 0), y: layout.top,
                           width: max(0, width - menu), height: PortraitChromeLayout.buttonSize)
        guard layout.mode == .standard else { return }

        let bottom = bounds.height - layout.metadataBottom
        var reserve: CGFloat = 0
        if !rail.isHidden {
            let size = rail.sizeThatFits(.zero)
            reserve = size.width + PortraitChromeLayout.railSpacing
            rail.frame = CGRect(x: rtl ? edge : bounds.width - edge - size.width,
                                y: bottom - PlayerPortraitChromePolicy.rightRailExtraBottomLift - size.height,
                                width: size.width, height: size.height)
        }
        let available = max(0, width - reserve)
        let height = metadata.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude)).height
        metadata.frame = CGRect(x: edge + (rtl ? reserve : 0), y: bottom - height, width: available, height: height)
        if !dock.isHidden {
            let inset = PlayerPortraitChromePolicy.bottomDockHorizontalPadding
            dock.frame = CGRect(x: inset, y: bounds.height - layout.seekBottom + PlayerPortraitChromePolicy.bottomDockTopPadding,
                                width: max(0, bounds.width - 2 * inset), height: PlayerPortraitChromePolicy.bottomDockHeight)
        }
    }
}
