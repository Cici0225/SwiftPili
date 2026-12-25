import UIKit

final class PlayerPlaybackErrorView: UIView {
	private let symbol = UIImageView()
	let heading = UILabel()
	let detail = UILabel()
	let retry = UIButton(type: .system)
	let switchCDN = UIButton(type: .system)
	let lowerQuality = UIButton(type: .system)
	private var fullscreen = false
	private var chrome = PlayerChromeInsets.zero
	private var onRetry: (() -> Void)?
	private var onSwitchCDN: (() -> Void)?
	private var onLowerQuality: (() -> Void)?

	override init(frame: CGRect) {
		super.init(frame: frame)
		overrideUserInterfaceStyle = .dark
		backgroundColor = .black.withAlphaComponent(0.82)
		symbol.contentMode = .scaleAspectFit
		symbol.isAccessibilityElement = false
		heading.textColor = .white
		heading.accessibilityTraits.insert(.header)
		heading.textAlignment = .center
		detail.textColor = .white.withAlphaComponent(0.84)
		detail.textAlignment = .center
		retry.accessibilityIdentifier = "player.retryButton"
		retry.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .touchUpInside)
		switchCDN.accessibilityIdentifier = "player.switchCDNButton"
		switchCDN.addAction(UIAction { [weak self] _ in self?.onSwitchCDN?() }, for: .touchUpInside)
		lowerQuality.accessibilityIdentifier = "player.lowerQualityButton"
		lowerQuality.addAction(UIAction { [weak self] _ in self?.onLowerQuality?() }, for: .touchUpInside)
		addSubview(symbol)
		addSubview(heading)
		addSubview(detail)
		addSubview(retry)
		addSubview(switchCDN)
		addSubview(lowerQuality)
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: PlayerPlaybackErrorView, _) in
			view.updateStyle()
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func configure(message: String, unavailability: PlaybackUnavailability?, fullscreen: Bool,
				   chrome: PlayerChromeInsets, accent: UIColor, onRetry: @escaping () -> Void,
				   onSwitchCDN: (() -> Void)? = nil, onLowerQuality: (() -> Void)? = nil) {
		self.fullscreen = fullscreen
		self.chrome = chrome
		let canRetry = unavailability?.isRetryable ?? true
		self.onRetry = canRetry ? onRetry : nil
		retry.isHidden = !canRetry
		retry.isEnabled = canRetry
		retry.tintColor = accent
		// Downgrade exits: only for retryable failures, so a dead stream is
		// never a full-screen dead end with Retry as the only way out.
		self.onSwitchCDN = canRetry ? onSwitchCDN : nil
		self.onLowerQuality = canRetry ? onLowerQuality : nil
		switchCDN.isHidden = self.onSwitchCDN == nil
		lowerQuality.isHidden = self.onLowerQuality == nil
		switchCDN.tintColor = accent
		lowerQuality.tintColor = accent
		heading.text = unavailability == nil ? String(localized: "Playback Failed") : String(localized: "Playback Unavailable")
		symbol.image = UIImage(systemName: unavailability?.symbolName ?? "exclamationmark.triangle.fill")
		symbol.tintColor = unavailability == nil ? .systemYellow : .white.withAlphaComponent(0.85)
		detail.text = message
		updateStyle()
	}

	func detach() {
		onRetry = nil
		onSwitchCDN = nil
		onLowerQuality = nil
		retry.isEnabled = false
	}

	private func updateStyle() {
		let subheadline = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
			for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 22, compatibleWith: traitCollection)
		heading.font = fullscreen ? .preferredFont(forTextStyle: .headline, compatibleWith: traitCollection) : subheadline
		symbol.preferredSymbolConfiguration = .init(font: fullscreen ? .preferredFont(forTextStyle: .title2, compatibleWith: traitCollection) : subheadline)
		detail.font = .preferredFont(forTextStyle: fullscreen ? .footnote : .caption1, compatibleWith: traitCollection)
		var config = UIButton.Configuration.filled()
		config.cornerStyle = .capsule
		config.image = UIImage(systemName: "arrow.clockwise")
		config.preferredSymbolConfigurationForImage = .init(font: subheadline)
		config.imagePadding = 6
		config.baseForegroundColor = .white
		config.attributedTitle = AttributedString(String(localized: "Retry"), attributes: AttributeContainer([.font: subheadline]))
		let inset = max(0, (44 - ceil(subheadline.lineHeight) - (fullscreen ? 16 : 10)) / 2)
		config.background.backgroundInsets = .init(top: inset, leading: 0, bottom: inset, trailing: 0)
		let padding: CGFloat = fullscreen ? 16 : 12
		config.contentInsets = .init(top: 0, leading: padding, bottom: 0, trailing: padding)
		retry.configuration = config
		for (button, title, symbolName) in [
			(switchCDN, String(localized: "Switch CDN"), "arrow.triangle.2.circlepath"),
			(lowerQuality, String(localized: "Lower Quality"), "arrow.down.circle"),
		] {
			var secondary: UIButton.Configuration
			if #available(iOS 26, *) {
				secondary = .glass()
			} else {
				secondary = .gray()
			}
			secondary.cornerStyle = .capsule
			secondary.image = UIImage(systemName: symbolName)
			secondary.preferredSymbolConfigurationForImage = .init(font: subheadline)
			secondary.imagePadding = 6
			secondary.baseForegroundColor = .white
			secondary.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: subheadline]))
			secondary.contentInsets = .init(top: 0, leading: padding, bottom: 0, trailing: padding)
			button.configuration = secondary
		}
		setNeedsLayout()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let top = chrome.top + (fullscreen ? 56 : 38)
		let bottom = fullscreen ? chrome.bottom + 16 : 12
		let width = max(0, bounds.width - 2 * (fullscreen ? chrome.horizontal + 24 : 20))
		let available = max(0, bounds.height - top - bottom)
		let gap: CGFloat = fullscreen ? 10 : 6
		let icon = symbol.intrinsicContentSize
		let titleHeight = ceil(heading.font.lineHeight)
		let hasDowngrade = !switchCDN.isHidden || !lowerQuality.isHidden
		let actionHeight: CGFloat = (retry.isHidden ? 0 : 44) + (hasDowngrade ? 44 + gap : 0)
		let line = ceil(detail.font.lineHeight)
		// Keep retry reachable when a short landscape stage or large text leaves little room.
		let vertical = fullscreen && available >= icon.height + titleHeight + line + actionHeight + 3 * gap
		let headerHeight = vertical ? icon.height + gap + titleHeight : max(icon.height, titleHeight)
		let textWidth = min(width, fullscreen ? 380 : 300)
		let actionGap = retry.isHidden ? 0 : max(0, gap + 4 - (retry.configuration?.background.backgroundInsets.top ?? 0))
		let room = available - headerHeight - gap - actionGap - actionHeight
		detail.numberOfLines = min(fullscreen ? 3 : 2, max(1, Int(room / line)))
		let textHeight = ceil(detail.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
		let height = headerHeight + gap + textHeight + actionGap + actionHeight
		let mid = bounds.midX
		let y = max(0, min(bounds.height - height, top + (available - height) / 2))
		if vertical {
			symbol.frame = CGRect(x: mid - icon.width / 2, y: y, width: icon.width, height: icon.height)
			heading.frame = CGRect(x: mid - width / 2, y: y + icon.height + gap, width: width, height: titleHeight)
		} else {
			let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
			let titleWidth = min(ceil(heading.intrinsicContentSize.width), max(0, width - icon.width - 6))
			let x = mid - (icon.width + 6 + titleWidth) / 2
			symbol.frame = CGRect(x: rtl ? x + titleWidth + 6 : x, y: y + (headerHeight - icon.height) / 2,
								  width: icon.width, height: icon.height)
			heading.frame = CGRect(x: rtl ? x : x + icon.width + 6, y: y, width: titleWidth, height: headerHeight)
		}
		detail.frame = CGRect(x: mid - textWidth / 2, y: y + headerHeight + gap, width: textWidth, height: textHeight)
		let actionWidth = min(width, max(44, ceil(retry.intrinsicContentSize.width)))
		retry.frame = CGRect(x: mid - actionWidth / 2, y: detail.frame.maxY + actionGap, width: actionWidth, height: retry.isHidden ? 0 : 44)
		if hasDowngrade {
			let buttons = [switchCDN, lowerQuality].filter { !$0.isHidden }
			let widths = buttons.map { min(width, max(44, ceil($0.intrinsicContentSize.width))) }
			let total = widths.reduce(0, +) + gap * CGFloat(max(0, buttons.count - 1))
			var x = mid - total / 2
			let y = retry.frame.maxY + gap
			for (button, buttonWidth) in zip(buttons, widths) {
				button.frame = CGRect(x: x, y: y, width: buttonWidth, height: 44)
				x += buttonWidth + gap
			}
		}
	}
}
