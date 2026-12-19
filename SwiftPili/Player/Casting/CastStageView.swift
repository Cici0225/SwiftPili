import UIKit

final class CastStageView: UIView {
    let cover = UIKitCoverBoxView()
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterialDark))
    private let glow = CAGradientLayer()
    private let glyphBadge = UIView()
    private let glyph = UIImageView()
    private let headline = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let live = UILabel()
    private let message = UILabel()
    let back = UIButton(type: .system)
    let quality = UIButton(type: .system)
    let volume = UIButton(type: .system)
    let fullscreen = UIButton(type: .system)
    let switchDevice = UIButton(type: .system)
    let disconnect = UIButton(type: .system)
    let seek = CompactSeekBar()
    let play = UIButton(type: .system)
    let backward = UIButton(type: .system)
    let forward = UIButton(type: .system)
    let time = UILabel()
    private var config = CastStageController.Configuration()
    private var coverSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1)
        cover.configureStyle(cornerRadius: 0, scrim: .none, showsBorder: false)
        cover.accessibilityElementsHidden = true
        addSubview(cover)
        blur.contentView.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        addSubview(blur)
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0)
        glow.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(glow)
        for item in [glyphBadge, headline, spinner, live, message, seek, time] { addSubview(item) }
        glyphBadge.isUserInteractionEnabled = false
        glyphBadge.layer.borderWidth = 0.75
        glyphBadge.addSubview(glyph)
        glyph.contentMode = .center
        live.text = LiveRoomPlaybackState.live.listBadgeText.map { "●  " + $0 }
        live.textColor = .systemRed
        live.font = .systemFont(ofSize: 10, weight: .bold)
        live.backgroundColor = .white.withAlphaComponent(0.1)
        live.clipsToBounds = true
        live.layer.cornerRadius = 9
        message.textColor = .white.withAlphaComponent(0.75)
        message.font = .preferredFont(forTextStyle: .caption1)
        for label in [headline, message, live, time] {
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.75
        }
        time.semanticContentAttribute = .forceLeftToRight
        for button in [back, quality, volume, fullscreen, switchDevice, disconnect, play, backward, forward] {
            button.tintColor = .white
            button.setTitleColor(.white, for: .normal)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.7
            button.backgroundColor = .white.withAlphaComponent(0.12)
            button.layer.borderWidth = 0.6
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
            addSubview(button)
        }
        quality.showsMenuAsPrimaryAction = true
        quality.accessibilityLabel = String(localized: "Resolution")
        quality.semanticContentAttribute = .forceRightToLeft
        quality.setImage(UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9)), for: .normal)
        volume.accessibilityLabel = String(localized: "Volume")
        switchDevice.accessibilityIdentifier = "cast.switchDevice"
        disconnect.accessibilityIdentifier = "cast.disconnect"
        disconnect.setImage(UIImage(systemName: "xmark"), for: .normal)
        disconnect.setTitle("  " + String(localized: "End Casting"), for: .normal)
        disconnect.tintColor = .systemRed
        disconnect.layer.borderColor = UIColor.systemRed.withAlphaComponent(0.45).cgColor
        play.backgroundColor = .white
        play.tintColor = .black
        backward.setImage(UIImage(systemName: "gobackward.15"), for: .normal)
        backward.accessibilityLabel = "-15s"
        forward.setImage(UIImage(systemName: "goforward.15"), for: .normal)
        forward.accessibilityLabel = "+15s"
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ next: CastStageController.Configuration, state: PlayerCastState, hasBack: Bool, hasToggle: Bool) {
        if config.coverURL != next.coverURL {
            cover.resetCover()
            coverSize = .zero
        }
        config = next
        cover.isHidden = next.coverURL?.isEmpty != false
        blur.isHidden = cover.isHidden
        glow.colors = [UIColor.biliAccent.withAlphaComponent(0.14).cgColor, UIColor.clear.cgColor]
        let exit = next.fullscreen && hasToggle
        back.isHidden = !exit && (!hasBack || next.reservedLeading > 0)
        back.setImage(UIImage(systemName: exit ? "chevron.left" : NavigationButtonStyle.back), for: .normal)
        back.accessibilityLabel = exit ? String(localized: "Exit fullscreen") : String(localized: "Back")
        fullscreen.isHidden = !hasToggle
        fullscreen.setImage(UIImage(systemName: exit ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"), for: .normal)
        fullscreen.accessibilityLabel = exit ? String(localized: "Exit fullscreen") : String(localized: "Enter fullscreen")

        var airPlay = false
        var connecting = false
        volume.isHidden = true
        message.text = nil
        switch state {
        case .castingDLNA(let device):
            headline.text = String(format: String(localized: "Casting to %@"), device.friendlyName)
            volume.isHidden = false
        case .castingAirPlay(let name):
            headline.text = String(format: String(localized: "AirPlay to %@"), name)
            airPlay = true
        case .connecting(let name):
            headline.text = String(format: String(localized: "Connecting to %@…"), name)
            connecting = true
        case .failed(let reason):
            headline.text = String(localized: "Casting Failed")
            message.text = reason
        case .idle:
            headline.text = nil
        }
        let failed = message.text != nil
        message.isHidden = message.text?.isEmpty != false
        live.isHidden = !config.isLive || failed
        if connecting { spinner.startAnimating() } else { spinner.stopAnimating() }
        let accent: UIColor = failed ? .systemOrange : .biliAccent
        glyph.tintColor = accent
        glyphBadge.backgroundColor = accent.withAlphaComponent(0.14)
        glyphBadge.layer.borderColor = accent.withAlphaComponent(0.28).cgColor
        glyph.image = UIImage(systemName: failed ? "exclamationmark.triangle.fill" : airPlay ? "airplayvideo" : "tv.fill")
        stopPulse()
        if !failed && !config.reduceMotion {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = connecting ? 0.45 : 0.78
            pulse.duration = connecting ? 0.5 : 1.2
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glyph.layer.add(pulse, forKey: "cast.pulse")
        }
        let action = failed ? String(localized: "Retry") : airPlay ? String(localized: "AirPlay Device") : String(localized: "Switch Device")
        switchDevice.setTitle("  " + action, for: .normal)
        switchDevice.setImage(UIImage(systemName: failed ? "arrow.clockwise" : airPlay ? "airplayvideo" : "tv"), for: .normal)
        play.isEnabled = !connecting && state.isActive
        play.isHidden = !state.isActive
        for item in [seek, backward, forward, time] { item.isHidden = play.isHidden || config.isLive }
        setNeedsLayout()
    }

    func stopPulse() { glyph.layer.removeAnimation(forKey: "cast.pulse") }

    func displayVolume(_ value: Int) {
        let symbol = switch value {
        case 0: "speaker.slash.fill"
        case 1...33: "speaker.wave.1.fill"
        case 34...66: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
        volume.setImage(UIImage(systemName: symbol), for: .normal)
        volume.accessibilityValue = "\(value)%"
    }

    func displayPlayback(_ playing: Bool) {
        play.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill"), for: .normal)
        play.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        cover.frame = bounds
        blur.frame = bounds
        if !cover.isHidden, let url = config.coverURL, coverSize != bounds.size {
            coverSize = bounds.size
            cover.setCover(request: UIKitCoverPipeline.request(urlString: url, drawnBox: coverSize,
                                                               scale: traitCollection.displayScale, onlyLoadFirstFrame: true))
        }
        let radius = max(220, bounds.height * 0.9)
        glow.frame = CGRect(x: bounds.midX - radius, y: 0, width: radius * 2, height: radius)
        let insets = config.insets
        let compact = bounds.height < 300
        let pad = compact ? max(12, insets.horizontal + 10) : max(18, insets.horizontal + 16)
        let top = compact ? max(6, insets.top + 4) : max(12, insets.top + 8)
        let bottom = compact ? max(5, insets.bottom + 3) : max(14, insets.bottom + 10)
        let width = max(0, bounds.width - 2 * pad)
        let height = max(0, bounds.height - top - bottom)
        let size: CGFloat = compact ? (height < 165 ? 26 : 30) : 36
        let spacing: CGFloat = compact ? 7 : 12
        let symbol = UIImage.SymbolConfiguration(pointSize: compact ? 12 : 15, weight: .semibold)
        for button in [back, volume, fullscreen, play, backward, forward, switchDevice, disconnect] {
            button.setPreferredSymbolConfiguration(symbol, forImageIn: .normal)
        }
        quality.titleLabel?.font = .systemFont(ofSize: compact ? 11 : 13, weight: .semibold)
        place(back, x: pad, y: top, width: size, height: size)
        var trailing = bounds.width - pad
        for button in [fullscreen, volume] where !button.isHidden {
            trailing -= size
            place(button, x: trailing, y: top, width: size, height: size)
            trailing -= spacing
        }
        let leading = pad + (back.isHidden ? config.reservedLeading : size) + spacing
        let menuWidth = min(quality.intrinsicContentSize.width + 24, max(0, trailing - leading))
        place(quality, x: trailing - menuWidth, y: top, width: menuWidth, height: size)

        let rowWidth = compact ? width : min(720, width)
        let start = bounds.midX - rowWidth / 2
        let rowY = bounds.height - bottom - size
        for (index, button) in [play, backward, forward].enumerated() {
            place(button, x: start + CGFloat(index) * (size + spacing), y: rowY, width: size, height: size)
        }
        let timeX = start + 3 * (size + spacing)
        time.font = .monospacedDigitSystemFont(ofSize: compact ? 11 : 13, weight: .semibold)
        time.textAlignment = effectiveUserInterfaceLayoutDirection == .rightToLeft ? .left : .right
        place(time, x: timeX, y: rowY, width: max(0, start + rowWidth - timeX), height: size)
        seek.frame = CGRect(x: start, y: rowY - (compact ? 25 : 30), width: rowWidth, height: 24)
        let end = play.isHidden ? bounds.height - bottom : seek.isHidden ? rowY : seek.frame.minY
        layoutStatus(top: top + size, bottom: end, width: min(width, compact ? 360 : 440), compact: compact, size: size)
    }

    private func layoutStatus(top: CGFloat, bottom: CGFloat, width: CGFloat, compact: Bool, size: CGFloat) {
        let available = max(0, bottom - top)
        let stacked = !compact && available >= 142
        let gap: CGFloat = stacked ? 12 : 5
        let badge: CGFloat = stacked ? 56 : 24
        let detail: CGFloat = message.isHidden ? 0 : (compact ? 18 : 34) + gap
        let titleHeight = min(stacked ? 48 : 25, max(0, available - size - gap - detail - (stacked ? badge + gap : 0)))
        let block = (stacked ? badge + gap : 0) + titleHeight + gap + detail + size
        var y = top + max(0, (available - block) / 2)
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: stacked ? 23 : 12, weight: .semibold)
        glyphBadge.layer.cornerRadius = badge / 2
        glyphBadge.isHidden = !stacked && titleHeight < badge
        if stacked {
            glyphBadge.frame = CGRect(x: bounds.midX - badge / 2, y: y, width: badge, height: badge)
            y += badge + gap
        }
        headline.font = .systemFont(ofSize: stacked ? 20 : 15, weight: .semibold)
        headline.numberOfLines = stacked ? 2 : 1
        let prefix: CGFloat = stacked || glyphBadge.isHidden ? 0 : badge + 7
        let suffix: CGFloat = (live.isHidden ? 0 : 55) + (spinner.isAnimating ? 27 : 0)
        let textWidth = max(0, min(width - prefix - suffix, headline.intrinsicContentSize.width + 1))
        var x = bounds.midX - (textWidth + prefix + suffix) / 2
        if !stacked { place(glyphBadge, x: x, y: y + (titleHeight - badge) / 2, width: badge, height: badge) }
        glyph.frame = glyphBadge.bounds
        x += prefix
        place(headline, x: x, y: y, width: textWidth, height: titleHeight)
        x += textWidth + 7
        place(live, x: x, y: y + (titleHeight - 18) / 2, width: 48, height: 18)
        if !live.isHidden { x += 55 }
        place(spinner, x: x, y: y + (titleHeight - 20) / 2, width: 20, height: 20)
        y += titleHeight + gap
        message.numberOfLines = compact ? 1 : 2
        message.frame = CGRect(x: bounds.midX - width / 2, y: y, width: width, height: max(0, detail - gap))
        y += detail
        let actionWidth = max(0, (width - gap) / 2)
        for button in [switchDevice, disconnect] {
            button.titleLabel?.font = .systemFont(ofSize: compact ? 12 : 15, weight: .medium)
            let w = min(actionWidth, button.intrinsicContentSize.width + (compact ? 24 : 34))
            let origin = bounds.midX + (button === switchDevice ? -gap / 2 - w : gap / 2)
            place(button, x: origin, y: y, width: w, height: size)
        }
    }

    private func place(_ item: UIView, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        let origin = effectiveUserInterfaceLayoutDirection == .rightToLeft ? bounds.width - x - width : x
        item.frame = CGRect(x: origin, y: y, width: width, height: height)
        if item is UIButton { item.layer.cornerRadius = height / 2 }
    }
}
