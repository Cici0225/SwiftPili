import SwiftUI
import UIKit

struct PlayerBottomChromeOwner: Equatable {
    let owner: String
    let lease: PlayerOwnerLease?
    let sceneID: UUID?
    let receipt: PlayerPresentationReceipt?
    let hostIdentity: UUID?

    @MainActor func isCurrent(for player: PlayerViewModel) -> Bool {
        guard let lease, lease.owner == owner, player.isCurrentOwner(lease, in: sceneID) else { return false }
        guard let receipt else { return true }
        guard let hostIdentity, receipt.context.ownerLease == lease else { return false }
        return player.isCurrentPresentationReceipt(receipt, hostIdentity: hostIdentity)
    }
}

struct PlayerBottomChromeLayout: Equatable {
    let horizontal: CGFloat
    let bottom: CGFloat
    let seekHeight: CGFloat

    static let buttonHeight: CGFloat = 44
    private static let fullscreenOuterPadding: CGFloat = 8
    var seekBottom: CGFloat { bottom + Self.buttonHeight }
    // The full-screen preview budget is measured inside the bar's outer padding.
    var previewBottomInset: CGFloat { seekBottom - Self.fullscreenOuterPadding }
    var mountsSeekStrip: Bool { seekHeight > 0 }

    static func resolve(insets: PlayerChromeInsets, showsTransport: Bool, fullscreen: Bool,
                        seekable: Bool, isOwner: Bool, hasURL: Bool, loadingCapsule: Bool) -> Self? {
        guard showsTransport else { return nil }
        return Self(insets: insets, fullscreen: fullscreen, seekable: seekable,
                    mountsSeekStrip: isOwner && (hasURL || loadingCapsule))
    }

    init(insets: PlayerChromeInsets, fullscreen: Bool, seekable: Bool, mountsSeekStrip: Bool) {
        horizontal = insets.horizontal + (fullscreen ? 0 : 12)
        bottom = fullscreen ? max(10, insets.bottom + 6) + Self.fullscreenOuterPadding
                            : insets.bottom + (seekable ? 26 : 14)
        seekHeight = fullscreen && seekable && mountsSeekStrip ? CompactSeekBar.rowHeight : 0
    }
}

@MainActor
final class PlayerBottomChromeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    struct Strip {
        var bar: CompactSeekBar.Configuration
        let source: PlayerBarScrub.Source?
        var preview: PlayerScrubPreviewBubble?
        var containerHeight: CGFloat = 0
        var topClearance: CGFloat = 0
        var animation: Animation?
    }

    let readout = PlayerTransportReadoutView()
    let mount = SeekStripMount()
    let buttons = PlayerChromeButtonRow()
    private var layout: PlayerBottomChromeLayout?
    private(set) var seekBar: CompactSeekBar?
    private var source: PlayerBarScrub.Source?
    private(set) var preview: PlayerSeekPreviewView?
    private var previewFraction: CGFloat = 0
    private var previewClearance: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isAccessibilityElement = false
        let scrim = layer as! CAGradientLayer
        scrim.locations = [0, 0.14, 0.30, 0.54, 0.72, 0.86, 1]
        let alphas: [CGFloat] = [0.46, 0.12, 0, 0, 0.18, 0.38, 0.56]
        scrim.colors = alphas.map {
            UIColor.black.withAlphaComponent($0).cgColor
        }
        addSubview(readout)
        addSubview(buttons)
        readout.isHidden = true
        buttons.isHidden = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (view: PlayerBottomChromeView, _: UITraitCollection) in view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(layout: PlayerBottomChromeLayout, leading: [PlayerChromeItem], trailing: [PlayerChromeItem]) {
        self.layout = layout
        if !layout.mountsSeekStrip { removeStrip() }
        readout.isHidden = false
        buttons.isHidden = false
        buttons.configure(leading: leading, trailing: trailing)
        setNeedsLayout()
    }

    func updateStrip(_ strip: Strip?) {
        guard layout?.mountsSeekStrip == true, let strip else { removeStrip(); return }
        // A pending tap has no scrub session yet. Retire its recognizer with the old source.
        if source != strip.source { removeStrip() }
        if seekBar == nil {
            let bar = CompactSeekBar()
            addSubview(bar)
            seekBar = bar
            source = strip.source
            setNeedsLayout()
        }
        var configuration = strip.bar
        configuration.enabled = configuration.enabled && strip.source != nil
        seekBar?.configure(configuration)
        seekBar?.accessibilityElementsHidden = !configuration.enabled
        seekBar?.isAccessibilityElement = configuration.enabled
        updatePreview(strip)
    }

    private func updatePreview(_ strip: Strip) {
        guard let bubble = strip.preview else {
            guard let previous = preview, previous.alpha != 0 else { return }
            if let animation = strip.animation {
                UIView.animate(animation) { previous.alpha = 0 } completion: { [weak self] in
                    guard self?.preview === previous, previous.alpha == 0 else { return }
                    previous.removeFromSuperview()
                    self?.preview = nil
                }
            } else {
                previous.removeFromSuperview()
                preview = nil
            }
            return
        }
        let view = preview ?? PlayerSeekPreviewView()
        view.configure(style: bubble.style, target: bubble.seekTime, duration: bubble.duration,
                       title: bubble.title, image: bubble.image, aspect: bubble.aspect,
                       fullscreen: bubble.fullscreen, speed: bubble.scrubSpeedMultiplier, accent: bubble.accent)
        previewFraction = strip.bar.progress.isFinite ? CGFloat(strip.bar.progress) : 0
        previewClearance = strip.containerHeight > 0 ? strip.containerHeight - strip.topClearance : nil
        if preview == nil {
            preview = view
            view.alpha = 0
            addSubview(view)
        }
        if view.alpha != 1 {
            if let animation = strip.animation {
                UIView.animate(animation) { view.alpha = 1 }
            } else {
                view.layer.removeAllAnimations()
                view.alpha = 1
            }
        }
        setNeedsLayout()
    }

    private func removeStrip() {
        source = nil
        seekBar?.reset()
        seekBar?.removeFromSuperview()
        seekBar = nil
        preview?.layer.removeAllAnimations()
        preview?.removeFromSuperview()
        preview = nil
    }

    func reset() {
        mount.detach()
        guard layout != nil else { return }
        removeStrip()
        layout = nil
        readout.isHidden = true
        buttons.isHidden = true
        readout.unbind()
        buttons.reset()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        mount.schedule()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layout else { return }
        let width = max(0, bounds.width - 2 * layout.horizontal)
        mount.resize(width)
        let buttonY = bounds.height - layout.seekBottom
        buttons.frame = CGRect(x: layout.horizontal, y: buttonY, width: width,
                               height: PlayerBottomChromeLayout.buttonHeight)
        let height = readout.intrinsicContentSize.height
        readout.frame = CGRect(x: layout.horizontal, y: buttonY - layout.seekHeight - height,
                               width: width, height: height)
        guard let seekBar else { return }
        seekBar.frame = CGRect(x: layout.horizontal, y: readout.frame.maxY, width: width, height: layout.seekHeight)
        guard let preview else { return }
        preview.isHidden = width <= 0
        let size = preview.sizeThatFits(CGSize(width: min(192, width), height: CGFloat.greatestFiniteMagnitude))
        let edge = min(100, width / 2)
        let center = min(max(previewFraction * width, edge), width - edge)
        let travel = previewClearance.map { min(54, max(28, $0 - layout.previewBottomInset - size.height)) } ?? 54
        preview.frame = CGRect(x: layout.horizontal + center - size.width / 2,
                               y: buttonY - travel - size.height, width: size.width, height: size.height)
    }

    // Only enabled controls intercept stage gestures.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
