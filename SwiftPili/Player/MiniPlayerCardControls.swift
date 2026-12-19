import UIKit

final class MiniPlayerCardButton: UIButton {
    enum Kind { case close, playback }

    private let kind: Kind
    private let disc = UIVisualEffectView()
    private let icon = UIImageView()
    private var opaqueDisc: Bool?
    private var playing: Bool?
    private var bottomInset: CGFloat = 6
    var rtl = false {
        didSet { if rtl != oldValue { setNeedsLayout() } }
    }

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        disc.isUserInteractionEnabled = false
        disc.accessibilityElementsHidden = true
        disc.clipsToBounds = true
        disc.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        icon.contentMode = .center
        icon.tintColor = .white
        icon.preferredSymbolConfiguration = .init(pointSize: kind == .close ? 10.5 : 11.5, weight: .bold)
        addSubview(disc)
        disc.contentView.addSubview(icon)
        if kind == .close {
            icon.image = UIImage(systemName: "xmark")
            accessibilityLabel = String(localized: "Close mini player")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    func setMaterial(reduceTransparency: Bool) {
        guard opaqueDisc != reduceTransparency else { return }
        opaqueDisc = reduceTransparency
        disc.layer.borderWidth = AppStroke.hairlineWidth
        disc.backgroundColor = reduceTransparency ? .secondarySystemGroupedBackground : .clear
        if reduceTransparency {
            disc.effect = nil
        } else if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            disc.effect = glass
            disc.cornerConfiguration = .capsule()
            disc.layer.borderWidth = 0
        } else {
            disc.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
    }

    func setPlayback(isPlaying: Bool, seekable: Bool, animated: Bool) {
        let inset: CGFloat = seekable ? 8 : 6
        if inset != bottomInset {
            bottomInset = inset
            setNeedsLayout()
        }
        guard playing != isPlaying else { return }
        accessibilityLabel = isPlaying ? String(localized: "Pause") : String(localized: "Play")
        let image = UIImage(systemName: isPlaying ? "pause.fill" : "play.fill")
        if animated, playing != nil, window != nil, let image {
            icon.setSymbolImage(image, contentTransition: .replace)
        } else {
            icon.image = image
        }
        playing = isPlaying
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter: CGFloat = kind == .close ? 26 : 28
        disc.frame = CGRect(x: rtl ? 6 : bounds.width - 6 - diameter,
                            y: kind == .close ? 6 : bounds.height - bottomInset - diameter,
                            width: diameter, height: diameter)
        disc.layer.cornerRadius = diameter / 2
        icon.frame = disc.bounds
    }
}

extension MiniPlayerCardView {
    static func makeLiveBadge() -> PlayerHUDCapsule {
        let dot = UIView()
        dot.backgroundColor = .systemRed
        dot.layer.cornerRadius = 2.75
        dot.widthAnchor.constraint(equalToConstant: 5.5).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 5.5).isActive = true
        let label = UILabel()
        label.font = MediaBadgeStyle.compact.font(traits: label.traitCollection)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.text = LiveRoomPlaybackState.live.listBadgeText
        let badge = PlayerHUDCapsule([dot, label], spacing: 4)
        badge.overrideUserInterfaceStyle = .dark
        badge.isUserInteractionEnabled = false
        badge.isAccessibilityElement = true
        badge.accessibilityLabel = label.text
        badge.accessibilityTraits = .staticText
        label.isAccessibilityElement = false
        badge.insets = .init(top: 3, left: 6, bottom: 3, right: 6)
        return badge
    }
}
