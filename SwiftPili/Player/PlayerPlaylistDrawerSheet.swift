import UIKit

// MARK: - Floating Playlist Capsule (VideoDetail Bottom Overlay)

final class FloatingPlaylistButton: UIButton {
    private let surface = UIVisualEffectView()
    private let playback = UIImageView()
    private let name = UILabel()
    private let order = UIImageView()
    private let position = UILabel()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.up"))
    private var onTap: (() -> Void)?
    private var opaqueSurface: Bool?
    private var playing: Bool?
    private var reduceMotion = false
    private(set) var animatingWaveform = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits.insert(.button)
        accessibilityIdentifier = "videoDetail.playlistCapsule"
        accessibilityHint = String(localized: "Open playlist")
        addTarget(self, action: #selector(openPlaylist), for: .touchUpInside)
        surface.clipsToBounds = true
        surface.isUserInteractionEnabled = false
        addSubview(surface)
        for view in [playback, name, order, position, chevron] {
            view.isAccessibilityElement = false
            view.isUserInteractionEnabled = false
            surface.contentView.addSubview(view)
        }
        for icon in [playback, order, chevron] { icon.contentMode = .scaleAspectFit }
        name.lineBreakMode = .byTruncatingTail
        name.textColor = .label
        position.textColor = .secondaryLabel
        position.adjustsFontSizeToFitWidth = true
        position.minimumScaleFactor = 0.6
        order.tintColor = .secondaryLabel
        chevron.tintColor = .tertiaryLabel
        updateFonts()
        updateBorder()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (view: FloatingPlaylistButton, _) in view.updateFonts()
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: FloatingPlaylistButton, _) in
            view.updateBorder()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(queue: PlaybackQueueContext, isPlaying: Bool, accent: UIColor,
                   reduceMotion: Bool, reduceTransparency: Bool, onTap: @escaping () -> Void) {
        self.onTap = onTap
        isEnabled = true
        let title = queue.playlistName ?? String(localized: "Playlist")
        let progress = "\(queue.displayIndex)/\(queue.totalCount)"
        name.text = title
        position.text = progress
        accessibilityLabel = String(format: String(localized: "Playing: %@"), title)
        accessibilityValue = progress
        order.isHidden = queue.playlistOrderMode == .sequential
        order.image = order.isHidden ? nil : UIImage(systemName: queue.playlistOrderMode.systemImage)
        playback.tintColor = accent
        if playing != isPlaying {
            playing = isPlaying
            playback.image = UIImage(systemName: isPlaying ? "waveform" : "list.bullet")
        }
        self.reduceMotion = reduceMotion
        syncWaveform()
        updateSurface(opaque: reduceTransparency)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func updateFonts() {
        func pointSize(_ style: UIFont.TextStyle) -> CGFloat {
            UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection).pointSize
        }
        let style = AppTypeScale.style(.controlLabel, isRegularWidth: traitCollection.horizontalSizeClass == .regular)
        name.font = .systemFont(ofSize: pointSize(style.uiTextStyle), weight: .medium)
        position.font = .monospacedDigitSystemFont(ofSize: pointSize(.caption1), weight: .medium)
        playback.preferredSymbolConfiguration = .init(pointSize: pointSize(.footnote), weight: .semibold)
        order.preferredSymbolConfiguration = .init(pointSize: pointSize(.caption2), weight: .semibold)
        chevron.preferredSymbolConfiguration = order.preferredSymbolConfiguration
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func updateBorder() {
        let border = AppStroke.glassBorder(for: traitCollection.userInterfaceStyle == .dark ? .dark : .light)
        surface.layer.borderColor = UIColor(border).resolvedColor(with: traitCollection).cgColor
    }

    private func updateSurface(opaque: Bool) {
        guard opaqueSurface != opaque else { return }
        opaqueSurface = opaque
        surface.backgroundColor = opaque ? UIColor(AppFill.card) : .clear
        surface.layer.borderWidth = AppStroke.hairlineWidth
        if opaque {
            surface.effect = nil
        } else if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            surface.effect = glass
            surface.cornerConfiguration = .capsule()
            surface.layer.borderWidth = 0
        } else {
            surface.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncWaveform()
    }

    private func syncWaveform() {
        let active = playing == true && window != nil && !reduceMotion
        guard active != animatingWaveform else { return }
        animatingWaveform = active
        if active {
            playback.addSymbolEffect(.variableColor.iterative, options: .repeating)
        } else {
            playback.removeAllSymbolEffects(animated: false)
        }
    }

    func reset() {
        onTap = nil
        isEnabled = false
        playing = nil
        syncWaveform()
    }

    @objc private func openPlaylist() {
        guard isEnabled, let onTap else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTap()
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled, onTap != nil else { return false }
        openPlaylist()
        return true
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        UIBezierPath(roundedRect: bounds, cornerRadius: min(bounds.width, bounds.height) / 2).contains(point)
    }

    override var intrinsicContentSize: CGSize {
        let views: [UIView] = [playback, name, order, position, chevron]
        let height = views.filter { !$0.isHidden }.map { $0.intrinsicContentSize.height }.max() ?? 0
        return CGSize(width: UIView.noIntrinsicMetric, height: ceil(height) + 20)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: intrinsicContentSize.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.frame = bounds
        surface.layer.cornerRadius = min(bounds.width, bounds.height) / 2
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let inset = min(14, bounds.width / 2)
        let width = bounds.width - 2 * inset
        let icon = ceil(playback.intrinsicContentSize.width)
        let mode = order.isHidden ? 0 : ceil(order.intrinsicContentSize.width)
        let count = ceil(position.intrinsicContentSize.width)
        let arrow = ceil(chevron.intrinsicContentSize.width)
        // Truncate the name first; shrink the remaining row only if it cannot fit on its own.
        let spacing: CGFloat = 8
        let fixed = icon + mode + count + arrow + spacing * (order.isHidden ? 5 : 6)
        let scale = min(1, width / max(1, fixed))
        let gap = spacing * scale
        var x = inset
        func place(_ view: UIView, _ w: CGFloat) {
            let height = min(bounds.height, ceil(view.intrinsicContentSize.height))
            view.frame = CGRect(x: rtl ? bounds.width - x - w : x, y: (bounds.height - height) / 2,
                                width: w, height: height)
            x += w + gap
        }
        place(playback, icon * scale)
        name.textAlignment = rtl ? .right : .left
        place(name, max(0, width - fixed))
        x += 2 * gap // Original spacer plus its second stack gap.
        if !order.isHidden { place(order, mode * scale) }
        place(position, count * scale)
        place(chevron, arrow * scale)
    }
}

extension PlaylistDrawerController {
    func makeNavigation(overlay: Bool) -> UINavigationController {
        let navigation = PlayerDrawerNavigation.make(root: overlay ? makeOverlay() : self, overlay: overlay)
        navigation.setNavigationBarHidden(overlay, animated: false)
        return navigation
    }
}
