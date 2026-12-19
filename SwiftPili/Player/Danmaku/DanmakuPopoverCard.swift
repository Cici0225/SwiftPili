import UIKit

struct DanmakuPopoverSelection: Equatable {
    let bullet: HitDanmakuBullet
    let cid: Int?
    let mode: PlayerMode
    let liked: Bool
    let likeEnabled: Bool
    let blockSenderEnabled: Bool
    let canReport: Bool

    func matches(_ other: Self) -> Bool {
        bullet == other.bullet && cid == other.cid && mode == other.mode
    }
}

enum DanmakuPopoverAction: Equatable {
    case dismiss, like, copy, blockSender, openMenu, blockText
    case report(DanmakuReportReason)
}

@MainActor
final class DanmakuPopoverCard: UIView {
    private let glass = DanmakuPopoverGlass(interactive: true)
    let preview = UILabel()
    let closeButton = ContentActionButton(type: .custom)
    let likeButton = ContentActionButton(type: .custom)
    let copyButton = ContentActionButton(type: .custom)
    let blockButton = ContentActionButton(type: .custom)
    let moreButton = ContentActionButton(type: .custom)
    private var selection: DanmakuPopoverSelection?
    var onAction: ((DanmakuPopoverAction) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        addSubview(glass)
        preview.numberOfLines = 2
        preview.lineBreakMode = .byTruncatingTail
        preview.textColor = .white.withAlphaComponent(0.92)
        preview.font = PlayerHUDCapsule.font(.caption1, weight: .medium)
        preview.adjustsFontForContentSizeCategory = true
        addSubview(preview)

        let actions: [(UIButton, DanmakuPopoverAction)] = [
            (closeButton, .dismiss), (likeButton, .like), (copyButton, .copy),
            (blockButton, .blockSender), (moreButton, .openMenu)
        ]
        for (button, action) in actions {
            addSubview(button)
            button.addAction(UIAction { [weak self] _ in
                self?.onAction?(action)
            }, for: action == .openMenu ? .menuActionTriggered : .touchUpInside)
        }
        moreButton.showsMenuAsPrimaryAction = true
        closeButton.accessibilityLabel = String(localized: "Close")
        moreButton.accessibilityLabel = NavigationButtonStyle.moreLabel
        styleButtons()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DanmakuPopoverCard, _) in
            view.styleButtons()
            view.superview?.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The 24pt close glyph has a 44pt target that extends above the card.
        super.point(inside: point, with: event) || closeButton.frame.contains(point)
    }

    private var accent: UIColor = .systemPink

    private func styleButtons() {
        style(closeButton, symbol: "xmark")
        style(moreButton, symbol: NavigationButtonStyle.more)
        style(copyButton, symbol: "doc.on.doc", title: String(localized: "Copy"))
        style(blockButton, symbol: "person.slash", title: String(localized: "Block Sender"))
        styleLikeButton()
    }

    private func styleLikeButton() {
        let liked = selection?.liked == true
        likeButton.accessibilityTraits = liked ? [.button, .selected] : .button
        style(likeButton, symbol: ContentActionKind.like.symbol(active: liked),
              title: liked ? String(localized: "Liked") : String(localized: "+1"), fill: liked ? accent : nil)
    }

    func configure(_ next: DanmakuPopoverSelection, accent: UIColor, reduceTransparency: Bool) {
        glass.configure(reduceTransparency: reduceTransparency)
        guard selection != next || self.accent != accent else { return }
        let rebuildMenu = selection?.matches(next) != true || selection?.canReport != next.canReport
        selection = next
        self.accent = accent
        preview.text = next.bullet.displayText
        styleLikeButton()
        likeButton.isEnabled = next.likeEnabled
        blockButton.isEnabled = next.blockSenderEnabled
        if rebuildMenu { moreButton.menu = menu(for: next) }
    }

    private func menu(for target: DanmakuPopoverSelection) -> UIMenu {
        // A system menu can outlive the selection it was opened for.
        let send: @MainActor (DanmakuPopoverAction) -> Void = { [weak self] action in
            guard let self, self.selection?.matches(target) == true else { return }
            self.onAction?(action)
        }
        var items: [UIMenuElement] = [
            UIAction(title: String(localized: "Block This Danmaku Text"), image: UIImage(systemName: "nosign")) { _ in
                send(.blockText)
            }
        ]
        if target.canReport {
            let reasons = DanmakuReportReason.allCases.map { reason in
                UIAction(title: reason.title) { _ in send(.report(reason)) }
            }
            items.append(UIMenu(title: String(localized: "Report"), image: UIImage(systemName: "exclamationmark.bubble"),
                                children: reasons))
        }
        return UIMenu(children: items)
    }

    private func style(_ button: UIButton, symbol: String, title: String? = nil, fill: UIColor? = nil) {
        let close = button === closeButton
        let more = button === moreButton
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.background.backgroundColor = fill ?? .white.withAlphaComponent(close ? 0.10 : 0.12)
        let horizontal: CGFloat = close ? 10 : (more ? 4 : 0)
        let vertical: CGFloat = close ? 10 : 5
        config.background.backgroundInsets = .init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
        config.baseForegroundColor = .white.withAlphaComponent(close ? 0.76 : (more ? 0.90 : (fill == nil ? 0.92 : 1)))
        config.image = UIImage(systemName: symbol)
        config.preferredSymbolConfigurationForImage = .init(font: PlayerHUDCapsule.font(
            more ? .caption1 : .caption2, weight: close ? .bold : .semibold))
        config.contentInsets = .zero
        if let title {
            config.title = title
            config.imagePadding = 4
            config.contentInsets = .init(top: 0, leading: 8, bottom: 0, trailing: 8)
            let font = PlayerHUDCapsule.font(.caption1)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var attributes = incoming
                attributes.font = font
                return attributes
            }
            config.titleLineBreakMode = .byTruncatingTail
            button.accessibilityLabel = title
        }
        button.configuration = config
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.75
    }

    func fit(width: CGFloat, compact: Bool) -> CGSize {
        let padding: CGFloat = compact ? 6 : 8
        let textWidth = max(0, width - 24 - 24 - 16)
        let textHeight = ceil(preview.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let rowTop = padding + max(24, textHeight + 4) + (compact ? 4 : 6)
        let rowHeight = max(44, ceil(PlayerHUDCapsule.font(.caption1).lineHeight) + 10)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func place(_ view: UIView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = CGRect(x: rtl ? width - x - w : x, y: y, width: w, height: h)
        }
        place(preview, 12, padding + 4, textWidth, textHeight)
        place(closeButton, width - 46, padding - 10, 44, 44)
        let chipWidth = max(0, (width - 24 - 44 - 3 * 6) / 3)
        for (index, chip) in [likeButton, copyButton, blockButton].enumerated() {
            place(chip, 12 + CGFloat(index) * (chipWidth + 6), rowTop, chipWidth, rowHeight)
        }
        place(moreButton, width - 56, rowTop + (rowHeight - 44) / 2, 44, 44)
        let size = CGSize(width: width, height: rowTop + rowHeight + padding)
        glass.frame = CGRect(origin: .zero, size: size)
        return size
    }
}
