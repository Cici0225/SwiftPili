import SwiftUI
import UIKit

@MainActor
struct ColorSettingsPreferences {
	var theme: AccentTheme?
	var customColor: CustomAccentColor?
	var scope: AccentScope
	let saveTheme: (AccentTheme) -> Void
	let saveCustom: (CustomAccentColor?) -> Void
	let saveScope: (AccentScope) -> Void

	static var live: Self {
		Self(theme: AccentTheme.current, customColor: CustomAccentColor.load(), scope: AccentScope.current,
			 saveTheme: {
				AccentTheme.current = $0
				AccentStore.shared.setCustomColor(nil)
				AccentStore.shared.reload()
			 },
			 saveCustom: { AccentStore.shared.setCustomColor($0) },
			 saveScope: { AccentScope.current = $0; AccentStore.shared.reload() })
	}

	var navigationColor: UIColor { customColor?.uiColor ?? UIColor(theme?.color ?? .accentColor) }
	var controlColor: UIColor { scope.includesControls ? navigationColor : UIColor(Color.accentColor) }
}

@MainActor
final class ColorSettingsPageController: UITableViewController {
	private(set) var preferences: ColorSettingsPreferences
	private var retired = false

	init(preferences: ColorSettingsPreferences = .live) {
		self.preferences = preferences
		super.init(style: .insetGrouped)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func viewDidLoad() {
		super.viewDidLoad()
		title = String(localized: "Color")
		tableView.tintColor = preferences.controlColor
		SettingsHubMenuCell.register(in: tableView)
	}

	func tearDown() { retired = true }

	override func numberOfSections(in tableView: UITableView) -> Int { 3 }

	override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
		switch section {
		case 0: AccentTheme.allCases.count + 1
		case 1: 1
		default: 1
		}
	}

	override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
		switch section {
		case 0: String(localized: "Accent Color")
		case 2: String(localized: "Preview")
		default: nil
		}
	}

	override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
		switch path.section {
		case 0 where path.row < AccentTheme.allCases.count: return themeCell(AccentTheme.allCases[path.row])
		case 0: return customColorCell()
		case 1 where path.row == 0:
			let selected = preferences.scope.pickerEquivalent
			let actions = AccentScope.selectableCases.map { scope in
				UIAction(title: scope.label, state: selected == scope ? .on : .off) { [weak self] _ in
					self?.selectScope(scope)
				}
			}
			let cell = SettingsHubMenuCell.dequeue(from: tableView, at: path)
			cell.configure(title: String(localized: "Apply Color To"), symbol: "paintpalette", tint: .secondaryLabel,
						   value: selected.label, actions: actions)
			return cell
		case 1: return UITableViewCell()
		default: return ColorSettingsPreviewCell(preferences: preferences)
		}
	}

	override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
		tableView.deselectRow(at: path, animated: false)
		guard !retired, path.section == 0, AccentTheme.allCases.indices.contains(path.row) else { return }
		let theme = AccentTheme.allCases[path.row]
		preferences.theme = theme
		preferences.customColor = nil
		preferences.saveTheme(theme)
		refreshColors()
	}

	func selectScope(_ scope: AccentScope) {
		guard !retired, AccentScope.selectableCases.contains(scope), preferences.scope.pickerEquivalent != scope else { return }
		preferences.scope = scope
		preferences.saveScope(scope)
		refreshColors()
	}

	private func refreshColors() {
		tableView.tintColor = preferences.controlColor
		guard !AppMotionPreferences.current.reducesGeometry, tableView.window != nil else {
			tableView.reloadData()
			return
		}
		UIView.transition(with: tableView, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
			self.tableView.reloadData()
		}
	}

	private func themeCell(_ theme: AccentTheme) -> UITableViewCell {
		let cell = UITableViewCell()
		let selected = preferences.customColor == nil && preferences.theme == theme
		let color = UIColor(theme.color)
		var content = UIListContentConfiguration.cell()
		content.text = String(localized: String.LocalizationValue(theme.rawValue))
		content.textProperties.numberOfLines = 0
		content.imageToTextPadding = AppSpacing.m
		content.image = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { _ in
			let dot = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 22, height: 22))
			color.setFill()
			dot.fill()
			UIColor.label.withAlphaComponent(0.14).setStroke()
			dot.lineWidth = AppStroke.hairlineWidth
			dot.stroke()
			if selected {
				let ring = UIBezierPath(ovalIn: CGRect(x: 0.75, y: 0.75, width: 24.5, height: 24.5))
				color.withAlphaComponent(0.45).setStroke()
				ring.lineWidth = 1.5
				ring.stroke()
			}
		}.withRenderingMode(.alwaysOriginal)
		cell.contentConfiguration = content
		cell.accessibilityTraits.insert(.button)
		if selected {
			cell.tintColor = color
			cell.accessoryType = .checkmark
			cell.accessibilityTraits.insert(.selected)
		}
		return cell
	}

	private func customColorCell() -> UITableViewCell {
		let cell = UITableViewCell()
		cell.selectionStyle = .none
		let current = preferences.customColor
			?? CustomAccentColor(uiColor: preferences.navigationColor)
		let title = UILabel()
		title.text = String(localized: "Custom Color")
		title.font = .preferredFont(forTextStyle: .body)
		let hex = UILabel()
		hex.text = preferences.customColor?.hexString
		hex.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
		hex.textColor = .secondaryLabel
		let well = UIColorWell()
		well.supportsAlpha = false
		well.selectedColor = current.uiColor
		well.accessibilityLabel = String(localized: "Custom Color")
		well.addAction(UIAction { [weak self, weak well] _ in
			guard let self, !retired, let color = well?.selectedColor else { return }
			applyCustom(CustomAccentColor(uiColor: color), reload: true)
		}, for: .valueChanged)
		let header = UIStackView(arrangedSubviews: [title, hex, well])
		header.alignment = .center
		header.spacing = AppSpacing.m
		well.setContentHuggingPriority(.required, for: .horizontal)

		var sliders: [UISlider] = []
		var rows: [UIView] = [header]
		let channels: [(String, Double, UIColor)] = [
			("R", current.red, .systemRed), ("G", current.green, .systemGreen), ("B", current.blue, .systemBlue),
		]
		for (index, channel) in channels.enumerated() {
			let label = UILabel()
			label.text = channel.0
			label.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
			label.textColor = channel.2
			label.widthAnchor.constraint(equalToConstant: 16).isActive = true
			let slider = UISlider()
			slider.minimumValue = 0
			slider.maximumValue = 255
			slider.value = Float(channel.1 * 255)
			slider.minimumTrackTintColor = channel.2
			slider.accessibilityLabel = channel.0
			slider.tag = index
			sliders.append(slider)
			let row = UIStackView(arrangedSubviews: [label, slider])
			row.alignment = .center
			row.spacing = AppSpacing.s
			rows.append(row)
		}
		for slider in sliders {
			slider.addAction(UIAction { [weak self] _ in
				guard let self, !retired else { return }
				let custom = CustomAccentColor(
					red: Double(sliders[0].value) / 255,
					green: Double(sliders[1].value) / 255,
					blue: Double(sliders[2].value) / 255)
				hex.text = custom.hexString
				well.selectedColor = custom.uiColor
				applyCustom(custom, reload: false)
			}, for: .valueChanged)
			slider.addAction(UIAction { [weak self] _ in
				self?.refreshColors()
			}, for: [.editingDidEnd, .touchUpInside, .touchUpOutside])
		}
		let stack = UIStackView(arrangedSubviews: rows)
		stack.axis = .vertical
		stack.spacing = AppSpacing.s
		stack.translatesAutoresizingMaskIntoConstraints = false
		cell.contentView.addSubview(stack)
		let margins = cell.contentView.layoutMarginsGuide
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: margins.topAnchor),
			stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
		])
		if preferences.customColor != nil {
			cell.accessoryType = .checkmark
			cell.tintColor = preferences.navigationColor
		}
		return cell
	}

	private func applyCustom(_ custom: CustomAccentColor, reload: Bool) {
		preferences.customColor = custom
		preferences.saveCustom(custom)
		tableView.tintColor = preferences.controlColor
		if reload { refreshColors() }
	}

}

private final class ColorSettingsPreviewCell: UITableViewCell {
	private let tabs = UIStackView()

	init(preferences: ColorSettingsPreferences) {
		super.init(style: .default, reuseIdentifier: nil)
		selectionStyle = .none
		isAccessibilityElement = false
		let navColor = preferences.navigationColor
		let accent = preferences.controlColor
		tabs.spacing = AppSpacing.l
		tabs.isLayoutMarginsRelativeArrangement = true
		tabs.directionalLayoutMargins = .init(top: AppSpacing.s, leading: AppSpacing.l,
											  bottom: AppSpacing.s, trailing: AppSpacing.l)
		tabs.backgroundColor = UIAccessibility.isReduceTransparencyEnabled ? .secondarySystemGroupedBackground : .tertiarySystemFill
		tabs.layer.borderWidth = AppStroke.hairlineWidth
		tabs.layer.borderColor = UIColor.separator.cgColor
		tabs.addArrangedSubview(chip("house.fill", color: navColor, fill: 0.14))
		tabs.addArrangedSubview(chip("bolt.horizontal.fill", color: .secondaryLabel))
		tabs.addArrangedSubview(chip("person.fill", color: .secondaryLabel))
		let centered = UIStackView(arrangedSubviews: [tabs])
		centered.axis = .vertical
		centered.alignment = .center

		let divider = UIView()
		divider.backgroundColor = AppDivider.standard.color
		AppDivider.constraint(for: divider).isActive = true
		let actions = UIStackView(arrangedSubviews: [
			chip(ContentActionKind.like.symbol(active: true), title: ContentActionKind.like.title, color: accent, fill: 0.12),
			chip("bitcoinsign.circle.fill", title: String(localized: "Coin"), color: accent, fill: 0.12),
			chip(ContentActionKind.favorite.symbol(active: true), title: ContentActionKind.favorite.title, color: accent, fill: 0.12)
		])
		actions.distribution = .fillEqually
		actions.spacing = AppSpacing.s
		let progress = UIProgressView(progressViewStyle: .default)
		progress.progress = 0.6
		progress.progressTintColor = accent
		let stack = UIStackView(arrangedSubviews: [centered, divider, actions, progress])
		stack.axis = .vertical
		stack.spacing = AppSpacing.m
		stack.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(stack)
		let margins = contentView.layoutMarginsGuide
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: margins.topAnchor, constant: AppSpacing.s),
			stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -AppSpacing.s),
			stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor)
		])
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		tabs.layer.cornerRadius = tabs.bounds.height / 2
	}

	private func chip(_ symbol: String, title: String? = nil, color: UIColor, fill: CGFloat = 0) -> UIButton {
		var config = UIButton.Configuration.plain()
		config.cornerStyle = .capsule
		config.image = UIImage(systemName: symbol)
		let size = UIFont.preferredFont(forTextStyle: title == nil ? .subheadline : .caption1).pointSize
		config.preferredSymbolConfigurationForImage = .init(pointSize: size, weight: .semibold)
		config.baseForegroundColor = color
		config.background.backgroundColor = color.withAlphaComponent(fill)
		config.contentInsets = .init(top: 6, leading: AppSpacing.m, bottom: 6, trailing: AppSpacing.m)
		if let title {
			config.title = title
			config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
				var result = attributes
				result.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .semibold)
				return result
			}
			config.imagePadding = 5
			config.background.strokeWidth = AppStroke.hairlineWidth
			config.background.strokeColor = color.withAlphaComponent(0.24)
		}
		let button = UIButton(configuration: config)
		button.isUserInteractionEnabled = false
		button.isAccessibilityElement = title != nil
		button.accessibilityTraits = .staticText
		button.titleLabel?.numberOfLines = 1
		button.titleLabel?.adjustsFontSizeToFitWidth = true
		return button
	}
}
