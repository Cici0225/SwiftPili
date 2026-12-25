import UIKit

/// Fullscreen layout v4 side controls: lock button on the left (centered,
/// slightly above middle) with the online viewer count under it, and a
/// resident screenshot button on the right at the same height. Material
/// matches the existing chrome tool buttons (ultra-thin dark blur capsule).
@MainActor
final class PlayerFullscreenSideControlsView: UIView {
	private let lockButton = UIButton(type: .system)
	private let screenshotButton = UIButton(type: .system)
	private let onlinePill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
	private let onlineLabel = UILabel()
	private var onToggleLock: (() -> Void)?
	private var onScreenshot: (() -> Void)?
	private var locked = false
	private var onlineText: String?
	var horizontalInset: CGFloat = 16 {
		didSet { if horizontalInset != oldValue { setNeedsLayout() } }
	}

	override init(frame: CGRect) {
		super.init(frame: frame)
		overrideUserInterfaceStyle = .dark
		lockButton.accessibilityIdentifier = "player.lock"
		screenshotButton.accessibilityIdentifier = "player.screenshot"
		screenshotButton.accessibilityLabel = String(localized: "Screenshot")
		lockButton.addTarget(self, action: #selector(toggleLock), for: .touchUpInside)
		screenshotButton.addTarget(self, action: #selector(screenshot), for: .touchUpInside)
		onlinePill.isUserInteractionEnabled = false
		onlinePill.clipsToBounds = true
		onlinePill.layer.cornerRadius = 12
		onlineLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
			for: .monospacedDigitSystemFont(ofSize: 12, weight: .semibold), maximumPointSize: 16)
		onlineLabel.textColor = .white.withAlphaComponent(0.92)
		onlineLabel.adjustsFontForContentSizeCategory = true
		onlinePill.contentView.addSubview(onlineLabel)
		addSubview(lockButton)
		addSubview(screenshotButton)
		addSubview(onlinePill)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError() }

	@objc private func toggleLock() { onToggleLock?() }
	@objc private func screenshot() { onScreenshot?() }

	func configure(locked: Bool, onlineText: String?,
				   onToggleLock: @escaping () -> Void, onScreenshot: @escaping () -> Void) {
		self.locked = locked
		self.onlineText = onlineText
		self.onToggleLock = onToggleLock
		self.onScreenshot = onScreenshot
		lockButton.accessibilityLabel = locked ? String(localized: "Unlock controls")
			: String(localized: "Lock controls")
		lockButton.accessibilityValue = locked ? String(localized: "On") : String(localized: "Off")
		apply(lockButton, symbol: locked ? "lock.fill" : "lock.open.fill",
			  color: locked ? .biliAccent : .white)
		apply(screenshotButton, symbol: "camera", color: .white)
		screenshotButton.isHidden = locked
		onlineLabel.text = onlineText
		onlinePill.isHidden = locked || onlineText == nil
		setNeedsLayout()
	}

	private func apply(_ button: UIButton, symbol: String, color: UIColor) {
		var config = UIButton.Configuration.plain()
		config.baseForegroundColor = color
		config.image = UIImage(systemName: symbol)
		config.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .semibold, scale: .medium)
		config.cornerStyle = .capsule
		config.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
		config.background.backgroundInsets = .init(top: 7, leading: 0, bottom: 7, trailing: 0)
		button.configuration = config
	}

	func setOnlineText(_ text: String?) {
		onlineText = text
		onlineLabel.text = text
		onlinePill.isHidden = locked || text == nil
		setNeedsLayout()
	}

	func reset() {
		onToggleLock = nil
		onScreenshot = nil
		onlineText = nil
		onlinePill.isHidden = true
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let size: CGFloat = 44
		let centerY = bounds.height * 0.42
		let y = centerY - size / 2
		lockButton.frame = CGRect(x: horizontalInset, y: y, width: size, height: size)
		screenshotButton.frame = CGRect(x: bounds.width - horizontalInset - size, y: y,
										width: size, height: size)
		if !onlinePill.isHidden {
			let textSize = onlineLabel.intrinsicContentSize
			let width = min(bounds.width - 2 * horizontalInset, ceil(textSize.width) + 20)
			onlinePill.frame = CGRect(x: horizontalInset, y: y + size + 2, width: width, height: 24)
			onlineLabel.frame = onlinePill.bounds.insetBy(dx: 10, dy: 0)
		}
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		let hit = super.hitTest(point, with: event)
		return hit === self ? nil : hit
	}
}
