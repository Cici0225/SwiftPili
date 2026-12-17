import UIKit

@MainActor
final class LiveRoomGlassButton: UIButton {
    private let glass = LiveRoomPillSurface()
    private let caption = UILabel()
    private let symbol = UIImageView()
    private var labelWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.isUserInteractionEnabled = false
        caption.textColor = .white
        caption.font = LiveRoomTypography.font(.footnote, weight: .semibold)
        caption.adjustsFontForContentSizeCategory = true
        symbol.tintColor = .white
        symbol.contentMode = .center
        [glass, caption, symbol].forEach { addSubview($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    func configure(icon: String, weight: UIFont.Weight, accessibility: String, reduceTransparency: Bool,
                   label: String? = nil, maxWidth: CGFloat = 0) {
        accessibilityLabel = accessibility
        glass.configure(glass: true, interactive: true, reduceTransparency: reduceTransparency)
        caption.text = label
        caption.isHidden = label == nil
        labelWidth = min(maxWidth, ceil(caption.intrinsicContentSize.width))
        let font = LiveRoomTypography.font(label == nil ? .body : .caption2, weight: weight)
        symbol.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(font: font))
        symbol.contentMode = symbol.intrinsicContentSize.width > (label == nil ? 24 : 12) ? .scaleAspectFit : .center
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        let side = LivePortraitHeaderBudget.controlSide
        guard !caption.isHidden else { return CGSize(width: side, height: side) }
        return CGSize(width: LivePortraitHeaderBudget.qualityChipChrome + labelWidth,
                      height: max(side, caption.intrinsicContentSize.height + 14))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = caption.isHidden ? 36 : caption.intrinsicContentSize.height + 14
        let width = caption.isHidden ? 36 : bounds.width
        glass.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        caption.frame = CGRect(x: 11, y: 0, width: max(0, bounds.width - LivePortraitHeaderBudget.qualityChipChrome),
                               height: bounds.height)
        symbol.frame = caption.isHidden ? glass.frame.insetBy(dx: 6, dy: 6)
            : CGRect(x: caption.frame.maxX + 4, y: 0, width: 12, height: bounds.height)
    }
}

@MainActor
final class LiveRoomTransportView: UIView {
    let playPause = UIButton(type: .custom)
    let fullscreen = LiveRoomGlassButton()
    let badge = LiveRoomBadgeView()
    private let pill = LiveRoomPillSurface()
    private var onToggle: (() -> Void)?
    private var onFullscreen: (() -> Void)?
    private var playing: Bool?
    private let side = LivePortraitOverlayMetrics.minimumInputHeight

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        pill.isUserInteractionEnabled = false
        [pill, playPause, badge, fullscreen].forEach { addSubview($0) }
        playPause.tintColor = .white
        playPause.accessibilityIdentifier = "live.playPause"
        fullscreen.accessibilityIdentifier = "live.fullscreen"
        playPause.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .touchUpInside)
        fullscreen.addAction(UIAction { [weak self] _ in self?.onFullscreen?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(playing: Bool, availability: LiveRoomAvailability, stats: @autoclosure () -> PlaybackStats,
                   showNetworkSpeed: Bool, isPlayerOwner: Bool, reduceTransparency: Bool, reduceMotion: Bool,
                   onToggle: @escaping () -> Void, onFullscreen: @escaping () -> Void) {
        self.onToggle = onToggle
        self.onFullscreen = onFullscreen
        pill.configure(glass: true, interactive: true, reduceTransparency: reduceTransparency)
        fullscreen.configure(icon: "arrow.up.left.and.arrow.down.right", weight: .semibold,
                             accessibility: String(localized: "Enter fullscreen"), reduceTransparency: reduceTransparency)
        if self.playing != playing {
            let image = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration:
                UIImage.SymbolConfiguration(font: LiveRoomTypography.font(.body, weight: .bold)))
            if self.playing != nil, !reduceMotion, let image {
                playPause.imageView?.setSymbolImage(image, contentTransition: .replace)
            }
            playPause.setImage(image, for: .normal)
            playPause.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
            self.playing = playing
        }
        badge.configureSpeed(availability: availability, stats: showNetworkSpeed && isPlayerOwner ? stats() : nil,
                             showsBackground: false, reduceTransparency: reduceTransparency)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func unbind() {
        onToggle = nil
        onFullscreen = nil
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: max(side, badge.intrinsicContentSize.height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playPause.frame = CGRect(x: 0, y: bounds.midY - side / 2, width: side, height: side)
        fullscreen.frame = playPause.frame.offsetBy(dx: bounds.width - side, dy: 0)
        let size = badge.intrinsicContentSize
        badge.frame = CGRect(x: side, y: bounds.midY - size.height / 2,
                             width: min(size.width, max(0, bounds.width - 2 * side - 8)), height: size.height)
        pill.frame = CGRect(x: 0, y: 0, width: badge.frame.maxX, height: bounds.height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
