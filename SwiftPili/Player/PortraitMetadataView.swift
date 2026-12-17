import UIKit

final class PortraitMetadataView: UIView {
    struct Content {
        var owner: String?
        var avatar = ""
        var title: String?
        var expanded = false
        var reserveFollow = false
        var showFollow = false
        var badge: String?
        var description: String?
        var stats: String?
        var onOwner: (() -> Void)?
        var onFollow: (() -> Void)?
        var onTitle: (() -> Void)?
        var onDetails: (() -> Void)?
    }

    private let owner = UIButton(type: .custom)
    private let avatar = PortraitAvatarImageView(frame: .zero)
    private let name = UILabel()
    private let follow = UIButton(type: .custom)
    private let title = UIButton(type: .custom)
    private let titleText = UILabel()
    private let summary = UIButton(type: .custom)
    private let stackIcon = UIImageView(image: UIImage(systemName: "square.stack.3d.up.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)))
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)))
    private let badge = UILabel()
    private let middle = UILabel()
    private let more = UILabel()
    private let separator = UIView()
    private var content = Content()

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        for button in [owner, follow, title, summary] {
            addSubview(button)
            button.addTarget(self, action: #selector(activate(_:)), for: .touchUpInside)
        }
        for label in [name, titleText] {
            label.textColor = .white
            label.isAccessibilityElement = false
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.45
            label.layer.shadowRadius = 2
            label.layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        owner.addSubview(avatar)
        owner.addSubview(name)
        owner.accessibilityIdentifier = "player.portrait.owner"
        title.addSubview(titleText)
        titleText.textColor = .white.withAlphaComponent(0.95)
        title.accessibilityIdentifier = "player.portrait.title"
        follow.accessibilityIdentifier = "player.portrait.follow"
        follow.setTitle(String(localized: "+ Follow"), for: .normal)
        follow.setTitleColor(.white, for: .normal)
        follow.setTitleColor(.white, for: .disabled)
        follow.titleLabel?.adjustsFontSizeToFitWidth = true
        follow.titleLabel?.minimumScaleFactor = 0.75
        for view in [stackIcon, badge, middle, more, chevron, separator] {
            view.isAccessibilityElement = false
            view.isUserInteractionEnabled = false
            summary.addSubview(view)
        }
        stackIcon.tintColor = .white.withAlphaComponent(0.92)
        badge.textColor = stackIcon.tintColor
        chevron.tintColor = .white.withAlphaComponent(0.9)
        middle.lineBreakMode = .byTruncatingTail
        middle.layer.shadowColor = UIColor.black.cgColor
        middle.layer.shadowRadius = 2
        middle.layer.shadowOffset = CGSize(width: 0, height: 1)
        separator.backgroundColor = .white.withAlphaComponent(0.22)
        summary.layer.cornerRadius = 12
        summary.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        updateFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: PortraitMetadataView, _) in
            view.updateFonts()
            view.configure(view.content)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateFonts() {
        let subheadline = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection).pointSize
        let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection).pointSize
        let small = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection).pointSize
        name.font = .systemFont(ofSize: min(subheadline, 21), weight: .semibold)
        titleText.font = .systemFont(ofSize: subheadline, weight: .medium)
        follow.titleLabel?.font = .systemFont(ofSize: min(caption, 16), weight: .semibold)
        badge.font = .monospacedDigitSystemFont(ofSize: min(small, 16), weight: .semibold)
    }

    @objc private func activate(_ sender: UIButton) {
        guard !sender.isHidden, sender.isEnabled, sender.isUserInteractionEnabled else { return }
        switch sender {
        case owner: content.onOwner?()
        case title: content.onTitle?()
        case follow: content.onFollow?()
        case summary: content.onDetails?()
        default: break
        }
    }

    func configure(_ next: Content) {
        content = next
        name.text = next.owner.map { $0.hasPrefix("@") ? $0 : "@" + $0 }
        owner.isHidden = next.owner == nil
        owner.accessibilityLabel = name.text
        owner.isUserInteractionEnabled = next.onOwner != nil
        owner.accessibilityTraits = next.onOwner == nil ? .staticText : .button
        follow.backgroundColor = .biliAccent
        follow.isHidden = owner.isHidden || !next.showFollow
        follow.isEnabled = next.onFollow != nil
        follow.alpha = follow.isEnabled ? 1 : 0.55
        title.isHidden = next.title == nil
        titleText.text = next.title
        titleText.numberOfLines = next.expanded && next.onDetails == nil ? 4 : 2
        title.accessibilityLabel = next.title
        title.isUserInteractionEnabled = next.onTitle != nil
        let episodes = next.badge != nil && next.description == nil
        let capsule = next.badge != nil || next.description != nil || next.onDetails != nil
        summary.isHidden = !capsule && next.stats == nil
        summary.accessibilityIdentifier = episodes ? "player.portrait.episodesBadge" : "player.portrait.descriptionEntry"
        summary.isUserInteractionEnabled = next.onDetails != nil
        summary.accessibilityTraits = next.onDetails == nil ? .staticText : .button
        summary.backgroundColor = capsule ? .black.withAlphaComponent(0.32) : .clear
        summary.layer.borderWidth = capsule ? 0.5 : 0
        middle.text = next.description ?? next.stats
        middle.font = capsule ? .systemFont(ofSize: badge.font.pointSize) : .preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        middle.textColor = .white.withAlphaComponent(capsule ? 0.84 : 0.74)
        middle.layer.shadowOpacity = capsule ? 0 : 0.45
        let link = episodes ? String(localized: "Episodes") : String(localized: "Details")
        let suffix = next.onDetails != nil || (episodes && middle.text == nil) ? link : nil
        summary.accessibilityLabel = [next.badge, middle.text, suffix].compactMap { $0 }.joined(separator: ", ")
        badge.text = next.badge
        more.text = suffix
        more.textColor = .white.withAlphaComponent(next.onDetails == nil ? 0.92 : 0.9)
        more.font = .systemFont(ofSize: badge.font.pointSize, weight: next.onDetails == nil ? .medium : .semibold)
        syncAvatar()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncAvatar()
    }

    private func syncAvatar() {
        if window != nil && !owner.isHidden {
            avatar.configure(url: content.avatar, size: 28, scale: traitCollection.displayScale)
        } else { avatar.cancel() }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let titleHeight = ceil(titleText.sizeThatFits(CGSize(width: max(1, size.width), height: .greatestFiniteMagnitude)).height)
        return CGSize(width: size.width, height: (owner.isHidden ? 0 : 36) + (title.isHidden ? 0 : titleHeight + 8) + 24)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        for label in [name, titleText, middle] { label.textAlignment = rtl ? .right : .left }
        func place(_ view: UIView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let available = view.superview?.bounds.width ?? width
            let w = max(0, w)
            view.frame = CGRect(x: rtl ? available - x - w : x, y: y, width: w, height: h)
        }
        let followText = (follow.title(for: .normal) ?? "") as NSString
        let labelSize = followText.size(withAttributes: [.font: follow.titleLabel?.font ?? UIFont.preferredFont(forTextStyle: .caption1)])
        let pill = min(max(0, width - 43), ceil(labelSize.width) + 20)
        let reserve = content.reserveFollow || !follow.isHidden ? pill + 8 : 0
        let ownerWidth = max(0, min(width - reserve, 35 + ceil(name.intrinsicContentSize.width)))
        place(owner, 0, 0, ownerWidth, 28)
        place(avatar, 0, 0, 28, 28)
        place(name, 35, 0, ownerWidth - 35, 28)
        let pillHeight = min(28, ceil(labelSize.height) + 8)
        place(follow, ownerWidth + 8, (28 - pillHeight) / 2, pill, pillHeight)
        follow.layer.cornerRadius = pillHeight / 2
        let top: CGFloat = owner.isHidden ? 0 : 36
        place(title, 0, top, width, max(0, bounds.height - top - 32))
        titleText.frame = title.bounds

        let inset = summary.layer.borderWidth > 0 ? min(10, width / 2) : 0
        let available = width - 2 * inset
        let arrowWidth = content.onDetails == nil ? 0 : min(available, chevron.intrinsicContentSize.width)
        let arrowSpace = arrowWidth == 0 ? 0 : min(available, arrowWidth + 2)
        let end = min(available, max(0, ceil(more.intrinsicContentSize.width)) + arrowSpace)
        let hasText = content.badge != nil || middle.text != nil
        let gap: CGFloat = end > 0 && hasText ? min(content.onDetails == nil ? 4 : 6, available - end) : 0
        let remaining = available - end - gap
        let iconWidth = stackIcon.intrinsicContentSize.width
        let iconSpace = content.badge != nil && remaining > iconWidth + 4 ? iconWidth + 4 : 0
        let start = min(remaining, max(0, ceil(badge.intrinsicContentSize.width)) + iconSpace)
        let space = remaining - start
        let divider: CGFloat = start > 0 && middle.text != nil && space > 22 ? 13 : 0
        let mid = start > 0 && divider == 0 ? 0 : min(space - divider, max(0, ceil(middle.intrinsicContentSize.width)))
        let total = start + divider + mid + gap + end + inset * 2
        place(summary, 0, bounds.height - 24, total, 24)
        stackIcon.isHidden = iconSpace == 0
        let iconHeight = stackIcon.intrinsicContentSize.height
        place(stackIcon, inset, (24 - iconHeight) / 2, iconWidth, iconHeight)
        place(badge, inset + iconSpace, 0, start - iconSpace, 24)
        separator.isHidden = divider == 0
        place(separator, inset + start + 6, 6.5, 1, 11)
        place(middle, inset + start + divider, 0, mid, 24)
        place(more, total - inset - end, 0, end - arrowSpace, 24)
        chevron.isHidden = arrowWidth == 0
        let arrowHeight = chevron.intrinsicContentSize.height
        place(chevron, total - inset - arrowWidth, (24 - arrowHeight) / 2, arrowWidth, arrowHeight)
    }
}
