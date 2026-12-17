import UIKit

extension UIButton {
    func configureEndedAction(_ title: String, symbol: String? = nil, style: UIFont.TextStyle,
                              accent: UIColor? = nil, iconOnly: Bool = false) {
        let font = PlayerHUDCapsule.font(style, weight: symbol == nil ? .medium : .semibold)
        var config = accent == nil ? UIButton.Configuration.tinted() : .filled()
        config.baseBackgroundColor = accent ?? .white
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.buttonSize = style == .caption1 ? .mini : style == .footnote ? .small : .medium
        config.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(font: font)) }
        if iconOnly {
            config.contentInsets = .zero
        } else {
            config.imagePadding = 4
            config.title = title
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = .init { incoming in
                var result = incoming
                result.font = font
                return result
            }
        }
        configuration = config
        accessibilityLabel = title
    }
}

private extension UIView {
    func stylePanel(radius: CGFloat, card: Bool = false) {
        backgroundColor = .white.withAlphaComponent(card ? 0.09 : 0.11)
        layer.cornerCurve = .continuous
        layer.cornerRadius = radius
        layer.borderWidth = 0.75
        layer.borderColor = UIColor.white.withAlphaComponent(card ? 0.14 : 0.16).cgColor
        clipsToBounds = true
    }

    func place(_ child: UIView, leading: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        let x = effectiveUserInterfaceLayoutDirection == .rightToLeft ? bounds.width - leading - width : leading
        child.frame = CGRect(x: x, y: y, width: width, height: height)
    }
}

private extension UIKitCoverBoxView {
    func show(_ source: String?, size: CGSize, radius: CGFloat) {
        configureStyle(cornerRadius: radius, scrim: .none, showsBorder: false)
        backgroundColor = .white.withAlphaComponent(0.08)
        imageView.backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        guard let source, !source.isEmpty else {
            resetCover()
            return
        }
        setCover(request: UIKitCoverPipeline.request(urlString: source, drawnBox: size, displayMode: .fill,
            requestsServerCrop: true, scale: UIKitCoverPipeline.resolvedDisplayScale(for: self)))
    }
}

final class PlayerEndedRecommendationButton: UIControl {
    private let cover = UIKitCoverBoxView()
    private let placeholder = PlayerHUDCapsule.symbol("play.rectangle.fill", size: 12)
    private let badge = UILabel()
    private let title = PlayerHUDCapsule.label(.caption1)
    private let author = PlayerHUDCapsule.label(.caption2, weight: .regular)
    private let chevron = PlayerHUDCapsule.symbol("chevron.forward", size: 11)
    private var item: PlayerEndedRecommendation?
    private var select: ((PlayerEndedRecommendation) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        placeholder.tintColor = .white.withAlphaComponent(0.35)
        chevron.tintColor = .white.withAlphaComponent(0.55)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.backgroundColor = .black.withAlphaComponent(0.72)
        badge.layer.cornerRadius = 4
        badge.layer.cornerCurve = .continuous
        badge.clipsToBounds = true
        cover.addSubview(placeholder)
        cover.addSubview(badge)
        title.textAlignment = .natural
        title.lineBreakMode = .byTruncatingTail
        author.textAlignment = .natural
        [cover, title, author, chevron].forEach { addSubview($0) }
        addTarget(self, action: #selector(activate), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.65 : 1 } }

    @objc private func activate() {
        if let item { select?(item) }
    }

    override func accessibilityActivate() -> Bool {
        guard !isHidden, item != nil, select != nil else { return false }
        activate()
        return true
    }

    func reset() {
        isHidden = true
        item = nil
        select = nil
        accessibilityIdentifier = nil
        accessibilityLabel = nil
        cover.resetCover()
    }

    func configure(_ item: PlayerEndedRecommendation, mini: Bool, thumbnail: CGSize, lines: Int,
                   select: @escaping (PlayerEndedRecommendation) -> Void) {
        self.item = item
        self.select = select
        isHidden = false
        stylePanel(radius: mini ? 9 : 10, card: !mini)
        chevron.isHidden = !mini
        title.text = item.title
        title.numberOfLines = lines
        author.text = item.authorName
        author.isHidden = item.authorName.isEmpty
        author.textColor = .white.withAlphaComponent(mini ? 0.7 : 0.68)
        cover.bounds.size = thumbnail
        cover.show(item.coverURL, size: thumbnail, radius: mini ? 6 : 8)
        placeholder.isHidden = item.coverURL?.isEmpty == false
        badge.font = .monospacedDigitSystemFont(ofSize: mini ? 9 : 10, weight: .semibold)
        badge.text = item.durationSeconds.flatMap { seconds -> String? in
            guard seconds > 0 else { return nil }
            return (seconds < 600 ? "0" : "") + FormatUtils.duration(seconds)
        }
        badge.isHidden = badge.text == nil
        accessibilityIdentifier = "player.endedRecommendation.\(item.id)"
        accessibilityLabel = [item.title, item.authorName, badge.text].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        setNeedsLayout()
    }

    private func titleHeight(_ width: CGFloat) -> CGFloat {
        ceil(title.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = max(0, size.width - (chevron.isHidden ? 12 : 104))
        let text = titleHeight(width) + (author.isHidden ? 0 : ceil(author.font.lineHeight) + (chevron.isHidden ? 2 : 1))
        let height = chevron.isHidden ? cover.bounds.height + 12 + text : max(36, text) + 8
        return CGSize(width: size.width, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let mini = !chevron.isHidden
        let thumb = cover.bounds.size
        place(cover, leading: mini ? 8 : 0, y: mini ? bounds.midY - 18 : 0, width: thumb.width, height: thumb.height)
        placeholder.frame = cover.bounds
        let margin: CGFloat = mini ? 3 : 5
        let badgeWidth = ceil(badge.intrinsicContentSize.width) + (mini ? 8 : 10)
        let badgeHeight = ceil(badge.font.lineHeight) + (mini ? 2 : 4)
        cover.place(badge, leading: thumb.width - margin - badgeWidth, y: thumb.height - margin - badgeHeight,
                    width: badgeWidth, height: badgeHeight)
        let x: CGFloat = mini ? 80 : 6
        let width = max(0, bounds.width - (mini ? 104 : 12))
        let height = titleHeight(width)
        let authorHeight = ceil(author.font.lineHeight)
        let y = mini ? (bounds.height - height - (author.isHidden ? 0 : authorHeight + 1)) / 2 : thumb.height + 6
        place(title, leading: x, y: y, width: width, height: height)
        place(author, leading: x, y: y + height + (mini ? 1 : 2), width: width, height: authorHeight)
        place(chevron, leading: bounds.width - 16, y: bounds.midY - 7, width: 8, height: 14)
    }
}

final class PlayerEndedCountdownView: UIView {
    let replay = UIButton(type: .system)
    let play = UIButton(type: .system)
    let cancel = UIButton(type: .system)
    private let actions = UIStackView()
    private let cover = UIKitCoverBoxView()
    private let shade = UIView()
    private let seconds = UILabel()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let bar = UIView()
    private let fill = CAShapeLayer()
    private let upcoming = PlayerHUDCapsule.label(.caption1, digits: true)
    private let title = PlayerHUDCapsule.label(.subheadline)
    private let author = PlayerHUDCapsule.label(.caption2, weight: .regular, alpha: 0.68)
    private var compact = false
    private var remaining: Int?
    private let coverSize = CGSize(width: 80, height: 45)

    override init(frame: CGRect) {
        super.init(frame: frame)
        shade.backgroundColor = .black.withAlphaComponent(0.32)
        cover.addSubview(shade)
        seconds.textAlignment = .center
        seconds.textColor = .white
        seconds.isAccessibilityElement = false
        seconds.adjustsFontSizeToFitWidth = true
        track.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
        for shape in [track, ring, fill] {
            shape.lineCap = .round
            shape.fillColor = nil
        }
        seconds.layer.addSublayer(track)
        seconds.layer.addSublayer(ring)
        bar.backgroundColor = .white.withAlphaComponent(0.2)
        bar.layer.addSublayer(fill)
        bar.accessibilityElementsHidden = true
        for label in [upcoming, title, author] { label.textAlignment = .natural }
        replay.accessibilityIdentifier = "player.replayButton"
        play.accessibilityIdentifier = "player.endedAutoAdvancePlayNow"
        cancel.accessibilityIdentifier = "player.endedAutoAdvanceCancel"
        actions.alignment = .center
        [replay, play, cancel].forEach { actions.addArrangedSubview($0) }
        let replayWidth = replay.widthAnchor.constraint(equalToConstant: 30)
        replayWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([replayWidth, replay.heightAnchor.constraint(equalToConstant: 30)])
        [cover, seconds, upcoming, title, author, bar, actions].forEach { addSubview($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        isHidden = true
        cover.resetCover()
        remaining = nil
        ring.removeAllAnimations()
        fill.removeAllAnimations()
    }

    func configure(_ state: PlayerEndedAutoAdvanceState, compact: Bool, showsReplay: Bool,
                   accent: UIColor, reduceMotion: Bool) {
        isHidden = false
        self.compact = compact
        stylePanel(radius: compact ? 12 : 14)
        cover.isHidden = compact || state.coverURL?.isEmpty != false
        cover.show(cover.isHidden ? nil : state.coverURL, size: coverSize, radius: 7)
        let diameter: CGFloat = compact ? 30 : cover.isHidden ? 38 : 28
        seconds.bounds.size = CGSize(width: diameter, height: diameter)
        let font = UIFont.monospacedDigitSystemFont(ofSize: diameter * 0.42, weight: .bold)
        seconds.font = UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor,
                              size: font.pointSize)
        seconds.text = "\(max(0, state.remainingSeconds))"
        upcoming.text = String(localized: "Up next in \(state.remainingSeconds)s")
        upcoming.font = PlayerHUDCapsule.font(compact ? .caption2 : .caption1, digits: true)
        upcoming.textColor = accent
        title.text = state.title.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Next Episode")
        title.font = PlayerHUDCapsule.font(compact ? .caption1 : .subheadline)
        author.text = state.authorName
        author.isHidden = compact || state.authorName?.isEmpty != false
        actions.spacing = compact ? 6 : 8
        let style: UIFont.TextStyle = compact ? .caption1 : .footnote
        replay.isHidden = !showsReplay
        replay.configureEndedAction(String(localized: "Replay"), symbol: "arrow.counterclockwise",
                                    style: .footnote, iconOnly: true)
        play.configureEndedAction(String(localized: "Play Now"), symbol: "play.fill", style: style, accent: accent)
        cancel.configureEndedAction(String(localized: "Cancel"), style: style)
        let progress = CGFloat(max(0.08, state.progress))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for shape in [ring, fill] {
            shape.strokeColor = accent.cgColor
            if reduceMotion {
                shape.removeAnimation(forKey: "strokeEnd")
            } else if let remaining, remaining != state.remainingSeconds {
                let animation = CABasicAnimation(keyPath: "strokeEnd")
                animation.fromValue = shape.presentation()?.strokeEnd ?? shape.strokeEnd
                animation.toValue = progress
                animation.duration = 0.25
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shape.add(animation, forKey: "strokeEnd")
            }
            shape.strokeEnd = progress
        }
        CATransaction.commit()
        remaining = state.remainingSeconds
        setNeedsLayout()
    }

    private var gap: CGFloat { compact ? 3 : 4 }
    private var barHeight: CGFloat { compact ? 2.5 : 3 }
    private var textHeight: CGFloat {
        ceil(upcoming.font.lineHeight) + ceil(title.font.lineHeight) + gap * 2 + barHeight
            + (author.isHidden ? 0 : ceil(author.font.lineHeight) + gap) + (compact ? 0 : 2)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let media = cover.isHidden ? seconds.bounds.height : coverSize.height
        let buttons = actions.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: size.width, height: max(media, textHeight, buttons.height) + (compact ? 18 : 20))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = compact ? 12 : 14
        let spacing: CGFloat = compact ? 10 : 12
        let diameter = seconds.bounds.width
        let media = cover.isHidden ? diameter : coverSize.width
        place(cover, leading: inset, y: bounds.midY - 22.5, width: coverSize.width, height: coverSize.height)
        shade.frame = cover.bounds
        place(seconds, leading: inset + (media - diameter) / 2, y: bounds.midY - diameter / 2,
              width: diameter, height: diameter)
        let fit = actions.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let start = inset + media + spacing
        let available = max(0, bounds.width - inset - start - spacing)
        let width = min(fit.width, max(0, available - min(64, available * 0.3)))
        place(actions, leading: bounds.width - inset - width, y: bounds.midY - fit.height / 2,
              width: width, height: fit.height)
        let textWidth = available - width
        var y = (bounds.height - textHeight) / 2
        for label in [upcoming, title, author] where !label.isHidden {
            let height = ceil(label.font.lineHeight)
            place(label, leading: start, y: y, width: textWidth, height: height)
            y += height + gap
        }
        place(bar, leading: start, y: y + (compact ? 0 : 2), width: textWidth, height: barHeight)
        bar.layer.cornerRadius = barHeight / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let center = CGPoint(x: diameter / 2, y: diameter / 2)
        for shape in [track, ring] {
            shape.frame = seconds.bounds
            shape.lineWidth = diameter == 38 ? 3 : 2.5
            shape.path = UIBezierPath(arcCenter: center, radius: diameter / 2, startAngle: -.pi / 2,
                                      endAngle: .pi * 1.5, clockwise: true).cgPath
        }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let left = CGPoint(x: barHeight / 2, y: barHeight / 2)
        let right = CGPoint(x: max(left.x, textWidth - left.x), y: left.y)
        let path = UIBezierPath()
        path.move(to: rtl ? right : left)
        path.addLine(to: rtl ? left : right)
        fill.frame = bar.bounds
        fill.path = path.cgPath
        fill.lineWidth = barHeight
        CATransaction.commit()
    }
}
