import UIKit

final class PortraitActionRailView: UIView {
    struct Identity: Equatable {
        let owner: PlayerOwnerLease
        let generation: Int
        let aid: Int
        let session: UUID
    }

    struct Content {
        let identity: Identity
        var liked = false
        var coined = false
        var favorited = false
        var commentsClosed = false
        var likes = 0
        var coins = 0
        var favorites = 0
        var comments = 0
        var shares = 0
        var onLike: (() -> Void)?
        var onTriple: (() -> Void)?
        var onCoin: (() -> Void)?
        var onFavorite: (() -> Void)?
        var onComments: (() -> Void)?
        var onShare: (() -> Void)?
    }

    // The combo control includes the ring. The four plain actions have a 44 pt minimum.
    private static let likeHeight: CGFloat = 48
    static var height: CGFloat { likeHeight + 4 * (44 + PlayerPortraitChromePolicy.rightRailItemSpacing) }
    private let like = TripleComboPillControl(style: .portrait)
    private let coin = PortraitRailButton(frame: .zero)
    var coinButton: UIView { coin }
    private let favorite = PortraitRailButton(frame: .zero)
    private let comments = PortraitRailButton(frame: .zero)
    private let share = PortraitRailButton(frame: .zero)
    private var content: Content?
    private var progress: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        addSubview(like)
        like.accessibilityIdentifier = "player.portrait.like"
        like.onHoldProgressChanged = { [weak self] value in
            self?.progress = value
            self?.styleComboCaption()
            self?.renderReactions()
        }
        for (button, name) in [(coin, "coin"), (favorite, "favorite"), (comments, "comments"), (share, "share")] {
            addSubview(button)
            button.accessibilityIdentifier = "player.portrait." + name
            button.addTarget(self, action: #selector(activate(_:)), for: .touchUpInside)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: PortraitActionRailView, _) in
            if let content = view.content { view.configure(content) }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        like.bounds.size = CGSize(width: bounds.width, height: Self.likeHeight)
        like.center = CGPoint(x: bounds.midX, y: Self.likeHeight / 2)
        var y = Self.likeHeight
        for button in [coin, favorite, comments, share] {
            y += PlayerPortraitChromePolicy.rightRailItemSpacing
            button.frame = CGRect(x: 0, y: y, width: bounds.width, height: button.rowHeight)
            y += button.rowHeight
        }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let rows = [coin, favorite, comments, share].reduce(Self.likeHeight) {
            $0 + PlayerPortraitChromePolicy.rightRailItemSpacing + $1.rowHeight
        }
        return CGSize(width: 48, height: rows)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelTracking() }
    }

    private func cancelTracking() {
        for button in [like, coin, favorite, comments, share] { button.cancelTracking(with: nil) }
        like.cancelHold()
        progress = 0
    }

    func reset() {
        content = nil
        cancelTracking()
        like.onTap = nil
        like.onTripleCombo = nil
        isUserInteractionEnabled = false
    }

    func configure(_ next: Content) {
        if content?.identity != next.identity || (content?.onTriple != nil && next.onTriple == nil) { cancelTracking() }
        content = next
        isUserInteractionEnabled = true
        like.onTap = next.onLike
        like.onTripleCombo = next.onTriple
        like.isEnabled = next.onLike != nil || next.onTriple != nil
        like.accessibilityHint = next.onTriple == nil ? nil : String(localized: "Hold for Triple Combo")
        like.configure(label: caption(next.likes, ContentActionKind.like.title), count: next.likes, isActive: next.liked, compact: true)
        styleComboCaption()
        like.accessibilityValue = next.likes.formatted()
        renderReactions()
        apply(comments, icon: "text.bubble", label: String(localized: "Comments"), count: next.comments, enabled: next.onComments != nil)
        comments.alpha = next.commentsClosed || !comments.isEnabled ? ContentActionStyle.disabledAlpha : 1
        apply(share, icon: ContentActionKind.share.symbol(), label: ContentActionKind.share.title, count: next.shares, enabled: next.onShare != nil)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func styleComboCaption() {
        // Keep tracking and the animated ring in the shared control; style only its app-owned stack.
        guard let stack = like.subviews.compactMap({ $0 as? UIStackView }).first,
              let ring = stack.arrangedSubviews.first,
              let caption = stack.arrangedSubviews.last as? UILabel else { return }
        like.layer.shadowOpacity = 0
        // Center the 26 pt ring in the original 30 pt icon slot, then leave 4 pt before the count.
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 2, leading: 0, bottom: 0, trailing: 0)
        stack.spacing = 6
        PortraitRailButton.style(symbol: ring, caption: caption, traits: traitCollection)
    }

    private func renderReactions() {
        guard let content else { return }
        let preview = TripleComboPreview(coined: content.coined, favorited: content.favorited, progress: progress)
        apply(coin, icon: ContentActionKind.coin.symbol(active: preview.coin), label: ContentActionKind.coin.title, count: content.coins,
              enabled: content.onCoin != nil, active: preview.coin)
        apply(favorite, icon: ContentActionKind.favorite.symbol(active: preview.favorite), label: ContentActionKind.favorite.title, count: content.favorites,
              enabled: content.onFavorite != nil, active: preview.favorite)
    }

    private func caption(_ count: Int, _ fallback: String) -> String {
        count > 0 ? FormatUtils.viewCount(count) : fallback
    }

    private func apply(_ button: PortraitRailButton, icon: String, label: String, count: Int, enabled: Bool, active: Bool = false) {
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : ContentActionStyle.disabledAlpha
        button.configure(icon: icon, caption: caption(count, label), active: active)
        button.accessibilityLabel = label
        button.accessibilityValue = count.formatted()
    }

    @objc private func activate(_ sender: UIButton) {
        guard sender.isEnabled else { return }
        switch sender {
        case coin: content?.onCoin?()
        case favorite: content?.onFavorite?()
        case comments: content?.onComments?()
        case share: content?.onShare?()
        default: break
        }
    }
}

private final class PortraitRailButton: UIButton {
    private let symbol = UIImageView()
    private let caption = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        for view in [symbol, caption] {
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            addSubview(view)
        }
        symbol.contentMode = .center
        caption.textAlignment = .center
        caption.adjustsFontSizeToFitWidth = true
        caption.minimumScaleFactor = 0.8
    }

    static func style(symbol: UIView, caption: UILabel, traits: UITraitCollection) {
        for view in [symbol, caption] {
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        symbol.layer.shadowOpacity = 0.5
        symbol.layer.shadowRadius = 3
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits).pointSize
        caption.font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
        caption.textColor = .white.withAlphaComponent(0.92)
        caption.layer.shadowOpacity = 0.45
        caption.layer.shadowRadius = 2
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            // Keep the closed-comments opacity on the button, independent of press feedback.
            symbol.alpha = isHighlighted ? ContentActionStyle.pressedAlpha : 1
            caption.alpha = symbol.alpha
        }
    }

    func configure(icon: String, caption text: String, active: Bool) {
        symbol.image = UIImage(systemName: icon,
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
        symbol.tintColor = active ? .biliAccent : .white
        Self.style(symbol: symbol, caption: caption, traits: traitCollection)
        caption.text = text
        accessibilityTraits = active ? [.button, .selected] : .button
        if !isEnabled { accessibilityTraits.insert(.notEnabled) }
        setNeedsLayout()
    }

    private var contentHeight: CGFloat { symbol.intrinsicContentSize.height + 4 + ceil(caption.font.lineHeight) }
    var rowHeight: CGFloat { max(44, contentHeight) }

    override func layoutSubviews() {
        super.layoutSubviews()
        symbol.frame = CGRect(x: 0, y: (bounds.height - contentHeight) / 2,
                              width: bounds.width, height: symbol.intrinsicContentSize.height)
        caption.frame = CGRect(x: 0, y: symbol.frame.maxY + 4, width: bounds.width, height: ceil(caption.font.lineHeight))
    }
}
