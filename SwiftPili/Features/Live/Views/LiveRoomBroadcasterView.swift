import UIKit

@MainActor
final class LiveAreaBreadcrumb: UIStackView {
    private let parent = UILabel()
    private let child = UILabel()
    let separator = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        spacing = 4
        alignment = .center
        for label in [parent, child] {
            label.font = LiveRoomTypography.font(.caption1)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .secondaryLabel
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        separator.image = UIImage(systemName: "chevron.compact.right", withConfiguration:
            UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        separator.tintColor = .tertiaryLabel
        [parent, separator, child].forEach { addArrangedSubview($0) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func configure(parentAreaName: String, areaName: String) {
        parent.text = parentAreaName
        child.text = areaName
        parent.isHidden = parentAreaName.isEmpty
        child.isHidden = areaName.isEmpty
        separator.isHidden = parent.isHidden || child.isHidden
        isHidden = parent.isHidden && child.isHidden
        isAccessibilityElement = !isHidden
        accessibilityLabel = [parentAreaName, areaName].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

@MainActor
final class LiveRoomBroadcasterView: UIControl {
    let avatar = PortraitAvatarImageView(frame: .zero)
    let status = LiveRoomBadgeView()
    let breadcrumb = LiveAreaBreadcrumb()
    let metadata = UIStackView()
    private let name = UILabel()
    private let viewers = UILabel()
    private let eye = UIImageView()
    private let divider = UIView()
    private let identity = UIStackView()
    private let lines = UIStackView()
    private var side: CGFloat = 0
    private var gap: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        clipsToBounds = true
        addSubview(avatar)
        addSubview(lines)
        avatar.isUserInteractionEnabled = false
        lines.isUserInteractionEnabled = false
        lines.axis = .vertical
        lines.alignment = .leading
        lines.addArrangedSubview(identity)
        lines.addArrangedSubview(metadata)
        identity.alignment = .center
        identity.addArrangedSubview(name)
        identity.addArrangedSubview(status)
        name.adjustsFontForContentSizeCategory = true
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.required, for: .horizontal)
        viewers.adjustsFontForContentSizeCategory = true
        viewers.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        eye.adjustsImageSizeForAccessibilityContentSizeCategory = true
        eye.setContentHuggingPriority(.required, for: .horizontal)
        divider.backgroundColor = .separator
        let hairline = divider.widthAnchor.constraint(equalToConstant: 0.5)
        hairline.priority = .defaultHigh
        hairline.isActive = true
        divider.heightAnchor.constraint(equalToConstant: 10).isActive = true
        metadata.alignment = .center
        metadata.spacing = 6
        [breadcrumb, divider, eye, viewers].forEach { metadata.addArrangedSubview($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(info: LiveRoomInfo, host: String, face: String?, availability: LiveRoomAvailability,
                   immersive: Bool, wide: Bool, showsPopularity: Bool, scale: CGFloat) {
        side = immersive ? LivePortraitHeaderBudget.avatarSide : (wide ? 40 : 36)
        gap = immersive ? LivePortraitHeaderBudget.interitemSpacing : (wide ? AppSpacing.m : 10)
        avatar.backgroundColor = .tertiarySystemFill
        avatar.tintColor = .secondaryLabel
        avatar.layer.borderColor = UIColor.label.withAlphaComponent(0.10).resolvedColor(with: traitCollection).cgColor
        avatar.configure(url: face ?? "", size: side, scale: scale)
        lines.spacing = immersive ? 1 : (wide ? 4 : 2)
        identity.spacing = immersive ? 4 : AppSpacing.s
        name.text = host
        name.font = LiveRoomTypography.font(wide ? .callout : .subheadline, weight: .semibold)
        name.textColor = immersive ? .white : .label
        name.adjustsFontSizeToFitWidth = !immersive
        name.minimumScaleFactor = 0.8
        let badgeText = immersive ? availability.announcedStatusText : (availability.isOffline ? nil : availability.statusText)
        status.isHidden = badgeText == nil
        if let badgeText {
            status.configureStatus(text: badgeText, color: UIColor(availability.statusColor), immersive: immersive)
        }
        breadcrumb.configure(parentAreaName: immersive ? "" : info.parentAreaName, areaName: immersive ? "" : info.areaName)
        divider.isHidden = breadcrumb.isHidden
        metadata.isHidden = !showsPopularity
        metadata.setCustomSpacing(immersive ? 3 : 4, after: eye)
        eye.image = UIImage(systemName: "eye", withConfiguration: UIImage.SymbolConfiguration(
            textStyle: immersive ? .caption2 : .caption1, scale: immersive ? .medium : .small))
        viewers.font = LiveRoomTypography.font(immersive ? .caption2 : .caption1, digits: !immersive)
        viewers.textColor = immersive ? .white.withAlphaComponent(0.76) : .secondaryLabel
        eye.tintColor = viewers.textColor
        let count = FormatUtils.viewCount(info.online)
        viewers.text = count
        let profile = info.uid > 0 ? String(localized: "Open \(host)'s profile") : nil
        isUserInteractionEnabled = profile != nil
        accessibilityTraits = profile == nil ? .staticText : .button
        accessibilityLabel = immersive ? [host, badgeText, info.title,
            showsPopularity ? String(localized: "\(count) viewers") : nil, profile]
            .compactMap { $0 }.joined(separator: ", ") : (profile ?? host)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        let size = lines.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: side + gap + ceil(size.width), height: max(side, ceil(size.height)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        avatar.frame = CGRect(x: 0, y: bounds.midY - side / 2, width: side, height: side)
        let height = lines.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        lines.frame = CGRect(x: side + gap, y: bounds.midY - height / 2,
                             width: max(0, bounds.width - side - gap), height: height)
    }
}

@MainActor
final class LiveRoomFollowButton: UIButton {
    private let content = UIStackView()
    private let check = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        content.isUserInteractionEnabled = false
        content.spacing = 4
        content.alignment = .center
        check.image = UIImage(systemName: "checkmark", withConfiguration:
            UIImage.SymbolConfiguration(font: LiveRoomTypography.font(.caption2, weight: .bold)))
        label.adjustsFontForContentSizeCategory = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.addArrangedSubview(check)
        content.addArrangedSubview(label)
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    func configure(following: Bool?, busy: Bool, immersive: Bool, accent: UIColor) {
        isHidden = following == nil
        isEnabled = following != nil && !busy
        guard let following else { return }
        check.isHidden = immersive || !following
        label.text = following ? String(localized: "Following") : String(localized: "+ Follow")
        accessibilityLabel = label.text
        label.font = immersive ? LiveRoomTypography.font(.caption1, weight: .semibold)
            : UIKitFeedFont.font(for: .controlLabel, weight: .semibold, traitCollection: traitCollection)
        label.textColor = following ? (immersive ? UIColor.white : .label).withAlphaComponent(0.85) : .white
        check.tintColor = label.textColor
        content.backgroundColor = following ? (immersive ? .white.withAlphaComponent(0.16) : .tertiarySystemFill) : accent
        content.isLayoutMarginsRelativeArrangement = true
        let x: CGFloat = immersive ? 10 : 14
        let y: CGFloat = immersive ? 5 : 7
        content.insetsLayoutMarginsFromSafeArea = false
        content.layoutMargins = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        guard !isHidden else { return .zero }
        let size = content.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ceil(size.width), height: max(ceil(size.height), LivePortraitOverlayMetrics.minimumInputHeight))
    }

    var capsuleHeight: CGFloat {
        isHidden ? 0 : ceil(content.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = capsuleHeight
        content.frame = CGRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
        content.layer.cornerRadius = height / 2
    }
}
