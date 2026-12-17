import UIKit

struct PlayerEndedOverlayLayout {
    enum Tier { case compact, medium, spacious }

    let area: CGRect
    let tier: Tier
    let count: Int
    let showsTitle: Bool
    let showsInlineReplay: Bool
    let showsSeparateReplay: Bool
    let bannerWidth: CGFloat
    let cardWidth: CGFloat
    let thumbnail: CGSize
    let titleLines: Int
    static let cardSpacing: CGFloat = 12

    init?(size: CGSize, fullscreen: Bool, portrait: Bool, insets: PlayerChromeInsets,
          transport: PlayerTransportPlacement, countdown: Bool, selectableCount: Int) {
        let top = insets.top + (fullscreen ? 60 : 52)
        let bottom = insets.bottom + (transport == .hostOwned ? 16 : fullscreen ? 104 : 86)
        let horizontal = portrait ? max(16, insets.horizontal) : insets.horizontal + (fullscreen ? 24 : 14)
        let width = size.width - horizontal * 2
        let height = size.height - top - bottom
        guard width > 1, height > 1 else { return nil }
        area = CGRect(x: horizontal, y: top, width: width, height: height)
        tier = height < 136 ? .compact : height < 252 ? .medium : .spacious
        let limit: Int
        switch tier {
        case .compact: limit = !countdown && size.height >= 205 && height >= 74 ? 1 : 0
        case .medium, .spacious: limit = height < 156 ? 0 : width >= 460 ? 3 : width >= 300 ? 2 : 1
        }
        count = min(limit, selectableCount)
        showsTitle = !countdown && (tier != .compact || (height >= 56 && count == 0))
        showsInlineReplay = countdown && tier == .medium && count == 0
        showsSeparateReplay = countdown && tier == .spacious
        bannerWidth = min(width, tier == .compact ? 390 : tier == .medium ? 560 : 540)

        if tier == .compact {
            cardWidth = min(width, 352)
            thumbnail = CGSize(width: 64, height: 36)
            titleLines = 1
        } else {
            let spacious = tier == .spacious
            let rowWidth = min(width, spacious ? 700 : 660)
            let header: CGFloat = spacious ? (countdown ? 136 : 92) : (countdown ? 86 : 44)
            let cardHeight = spacious ? max(120, min(height - header, 220)) : max(84, height - header)
            titleLines = cardHeight >= 155 ? 2 : 1
            let thumbLimit = max(56, cardHeight - (spacious ? 20 : 0) - (titleLines == 2 ? 52 : 42))
            let columns = CGFloat(max(1, count))
            let columnWidth = (rowWidth - Self.cardSpacing * (columns - 1)) / columns
            cardWidth = max(min(rowWidth, 120), min(columnWidth, thumbLimit * 16 / 9, 216))
            thumbnail = CGSize(width: cardWidth, height: max(1, (cardWidth * 9 / 16).rounded()))
        }
    }
}

final class PlayerEndedOverlayView: UIView {
    struct Configuration {
        let isFullscreen: Bool
        let isPortraitFullscreen: Bool
        let chromeInsets: PlayerChromeInsets
        let transportPlacement: PlayerTransportPlacement
        let autoAdvance: PlayerEndedAutoAdvanceState?
        let recommendations: [PlayerEndedRecommendation]
        let onReplay: () -> Void
        let onNextEpisode: (() -> Void)?
        let onPlayAutoAdvanceNow: () -> Void
        let onCancelAutoAdvance: () -> Void
        let onSelectRecommendation: ((PlayerEndedRecommendation) -> Void)?
        let reduceMotion: Bool
        let reduceTransparency: Bool
        let accent: UIColor
    }

    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let shade = UIView()
    private let gradient = CAGradientLayer()
    private let content = UIView()
    private let title = PlayerHUDCapsule.label(.headline)
    private let actions = UIStackView()
    private let replay = UIButton(type: .system)
    private let nextEpisode = UIButton(type: .system)
    private let banner = PlayerEndedCountdownView()
    private let section = PlayerHUDCapsule.label(.caption1, alpha: 0.72)
    private let cards = (0..<3).map { _ in PlayerEndedRecommendationButton() }
    private var configuration: Configuration?
    private var renderedSize: CGSize?

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        blur.alpha = 0.55
        blur.isUserInteractionEnabled = false
        shade.isUserInteractionEnabled = false
        gradient.colors = [UIColor.black.withAlphaComponent(0.32).cgColor, UIColor.clear.cgColor,
                           UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.38).cgColor]
        gradient.locations = [0, 0.28, 0.72, 1]
        shade.layer.addSublayer(gradient)
        addSubview(blur)
        addSubview(shade)
        addSubview(content)
        title.text = String(localized: "Playback Ended")
        section.text = String(localized: "Recommended")
        section.textAlignment = .natural
        replay.accessibilityIdentifier = "player.replayButton"
        nextEpisode.accessibilityIdentifier = "player.endedNextEpisodeButton"
        replay.addTarget(self, action: #selector(replayTapped), for: .touchUpInside)
        banner.replay.addTarget(self, action: #selector(replayTapped), for: .touchUpInside)
        nextEpisode.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)
        banner.play.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        banner.cancel.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        actions.alignment = .center
        actions.addArrangedSubview(replay)
        actions.addArrangedSubview(nextEpisode)
        [title, banner, actions, section].forEach { content.addSubview($0) }
        cards.forEach { content.addSubview($0) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self,
                                 UITraitDisplayScale.self]) { (view: PlayerEndedOverlayView, _) in
            view.renderedSize = nil
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func replayTapped() { configuration?.onReplay() }
    @objc private func nextTapped() { configuration?.onNextEpisode?() }
    @objc private func playTapped() { configuration?.onPlayAutoAdvanceNow() }
    @objc private func cancelTapped() { configuration?.onCancelAutoAdvance() }

    func configure(_ value: Configuration) {
        configuration = value
        blur.isHidden = value.reduceTransparency
        gradient.isHidden = value.reduceTransparency
        shade.backgroundColor = .black.withAlphaComponent(value.reduceTransparency ? 0.86 : 0.62)
        renderedSize = nil
        setNeedsLayout()
    }

    private func hideContent() {
        content.isHidden = true
        banner.reset()
        cards.forEach { $0.reset() }
    }

    func reset() {
        configuration = nil
        hideContent()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard renderedSize != bounds.size else { return }
        renderedSize = bounds.size
        blur.frame = bounds
        shade.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = shade.bounds
        CATransaction.commit()
        guard let value = configuration,
              let layout = PlayerEndedOverlayLayout(size: bounds.size, fullscreen: value.isFullscreen,
                  portrait: value.isPortraitFullscreen, insets: value.chromeInsets, transport: value.transportPlacement,
                  countdown: value.autoAdvance != nil,
                  selectableCount: value.onSelectRecommendation == nil ? 0 : value.recommendations.count)
        else {
            hideContent()
            return
        }

        content.isHidden = false
        let width = layout.area.width
        let compact = layout.tier == .compact
        let spacious = layout.tier == .spacious
        let inline = layout.tier == .medium && layout.count > 0
        title.isHidden = !layout.showsTitle
        actions.isHidden = value.autoAdvance != nil && !layout.showsSeparateReplay
        section.isHidden = !spacious || layout.count == 0
        var y: CGFloat = 0
        if let countdown = value.autoAdvance {
            banner.configure(countdown, compact: compact, showsReplay: layout.showsInlineReplay,
                             accent: value.accent, reduceMotion: value.reduceMotion)
            let size = banner.sizeThatFits(CGSize(width: layout.bannerWidth, height: layout.area.height))
            banner.frame = CGRect(x: (width - size.width) / 2, y: 0, width: size.width, height: size.height)
            y = size.height
        } else {
            banner.reset()
        }

        if !actions.isHidden {
            let small = compact || inline || layout.showsSeparateReplay
            actions.spacing = small ? 8 : 12
            let style: UIFont.TextStyle = small ? .footnote : .subheadline
            replay.configureEndedAction(String(localized: "Replay"), symbol: "arrow.counterclockwise",
                                        style: style, accent: layout.showsSeparateReplay ? nil : value.accent)
            nextEpisode.isHidden = value.onNextEpisode == nil || value.autoAdvance != nil
            nextEpisode.configureEndedAction(String(localized: "Next Episode"), symbol: "forward.end.fill", style: style)
            let fit = actions.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let actionWidth = min(width, fit.width)
            title.font = PlayerHUDCapsule.font(compact ? .caption1 : spacious ? .headline : .subheadline,
                                              weight: compact ? .medium : .semibold)
            title.textColor = .white.withAlphaComponent(compact ? 0.84 : spacious ? 0.92 : 0.88)
            let titleHeight = ceil(title.font.lineHeight)
            if inline {
                let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
                let labelWidth = min(title.intrinsicContentSize.width, max(0, width - actionWidth - 12))
                let gap: CGFloat = labelWidth > 0 ? 12 : 0
                let x = (width - labelWidth - gap - actionWidth) / 2
                y = max(titleHeight, fit.height)
                title.frame = CGRect(x: rtl ? x + actionWidth + gap : x, y: (y - titleHeight) / 2,
                                     width: labelWidth, height: titleHeight)
                actions.frame = CGRect(x: rtl ? x : x + labelWidth + gap, y: (y - fit.height) / 2,
                                       width: actionWidth, height: fit.height)
            } else {
                if layout.showsTitle {
                    title.frame = CGRect(x: 0, y: 0, width: width, height: titleHeight)
                    y = titleHeight
                }
                if y > 0 { y += compact ? 6 : spacious ? 12 : 10 }
                actions.frame = CGRect(x: (width - actionWidth) / 2, y: y, width: actionWidth, height: fit.height)
                y += fit.height
            }
        }
        y += layoutCards(layout, value: value, after: y)
        content.frame = CGRect(x: layout.area.minX, y: layout.area.midY - y / 2, width: width, height: y)
    }

    private func layoutCards(_ layout: PlayerEndedOverlayLayout, value: Configuration, after header: CGFloat) -> CGFloat {
        for card in cards.dropFirst(layout.count) { card.reset() }
        guard layout.count > 0, let select = value.onSelectRecommendation else { return 0 }
        let mini = layout.tier == .compact
        let spacing = PlayerEndedOverlayLayout.cardSpacing
        let width = layout.cardWidth
        let rowWidth = CGFloat(layout.count) * (width + spacing) - spacing
        let x = (layout.area.width - rowWidth) / 2
        var y = header + (mini ? 7 : layout.tier == .medium ? 12 : 18)
        if !section.isHidden {
            section.frame = CGRect(x: x, y: y, width: rowWidth, height: ceil(section.font.lineHeight))
            y = section.frame.maxY + 8
        }
        var rowHeight: CGFloat = 0
        for index in 0..<layout.count {
            let card = cards[index]
            card.configure(value.recommendations[index], mini: mini, thumbnail: layout.thumbnail,
                           lines: layout.titleLines, select: select)
            let height = card.sizeThatFits(CGSize(width: width, height: layout.area.height)).height
            let column = effectiveUserInterfaceLayoutDirection == .rightToLeft ? layout.count - index - 1 : index
            card.frame = CGRect(x: x + CGFloat(column) * (width + spacing), y: y, width: width, height: height)
            rowHeight = max(rowHeight, height)
        }
        return y + rowHeight - header
    }
}
