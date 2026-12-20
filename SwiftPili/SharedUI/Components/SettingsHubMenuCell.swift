import UIKit

struct SettingsMenuChoice {
	let label: String
	let selected: Bool
	let enabled: Bool
	let select: @MainActor () -> Void
}

/// Keep the presenting row attached through UIKit's dismissal animation.
/// A page only needs its latest pending refresh.
@MainActor
final class SettingsMenuUpdates {
	private var active: ObjectIdentifier?
	private var pending: (() -> Void)?

	func presentationChanged(_ id: ObjectIdentifier, presented: Bool) {
		if presented {
			active = id
		} else if active == id {
			let refresh = pending
			reset()
			refresh?()
		}
	}

	func deferIfPresented(_ update: @escaping () -> Void) -> Bool {
		guard active != nil else { return false }
		pending = update
		return true
	}

	func reset() {
		active = nil
		pending = nil
	}
}

private final class SettingsMenuButton: UIButton {
	var presentationChanged: ((ObjectIdentifier, Bool) -> Void)?
	let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))

	// UIKit uses the button's bounds for the glass transition. Expand only its hit area.
	override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
		guard isEnabled, let row = superview else { return false }
		return row.bounds.contains(convert(point, to: row))
	}

	override var accessibilityFrame: CGRect {
		get {
			guard let row = superview else { return super.accessibilityFrame }
			return UIAccessibility.convertToScreenCoordinates(row.bounds, in: row)
		}
		set { super.accessibilityFrame = newValue }
	}

	override func menuAttachmentPoint(for configuration: UIContextMenuConfiguration) -> CGPoint {
		chevron.center
	}

	override func contextMenuInteraction(
		_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
		animator: (any UIContextMenuInteractionAnimating)?
	) {
		super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
		presentationChanged?(ObjectIdentifier(configuration), true)
	}

	override func contextMenuInteraction(
		_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
		animator: (any UIContextMenuInteractionAnimating)?
	) {
		super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
		let id = ObjectIdentifier(configuration)
		let finish = { [presentationChanged] in presentationChanged?(id, false) }
		if let animator {
			animator.addCompletion { finish() }
		} else {
			finish()
		}
	}
}

final class SettingsHubMenuCell: UITableViewCell {
	private let button = SettingsMenuButton(type: .system)
	var menuPresentationChanged: ((ObjectIdentifier, Bool) -> Void)? {
		get { button.presentationChanged }
		set { button.presentationChanged = newValue }
	}
	private let content = UIListContentView(configuration: .valueCell())
	private var valueLeading: NSLayoutConstraint?
	static let identifier = "SettingsHubMenuCell"
	private var revision = 0

	static func register(in table: UITableView) {
		table.register(SettingsHubMenuCell.self, forCellReuseIdentifier: identifier)
	}

	static func dequeue(from table: UITableView, at path: IndexPath) -> SettingsHubMenuCell {
		guard let cell = table.dequeueReusableCell(withIdentifier: identifier, for: path) as? SettingsHubMenuCell else {
			preconditionFailure("Unexpected settings menu cell registration")
		}
		return cell
	}

	override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
		super.init(style: style, reuseIdentifier: reuseIdentifier)
		selectionStyle = .none
		isAccessibilityElement = false
		content.accessibilityElementsHidden = true
		button.showsMenuAsPrimaryAction = true
		let chevron = button.chevron
		chevron.tintColor = .secondaryLabel
		chevron.isAccessibilityElement = false
		chevron.setContentHuggingPriority(.required, for: .horizontal)
		chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
		chevron.translatesAutoresizingMaskIntoConstraints = false
		content.translatesAutoresizingMaskIntoConstraints = false
		button.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(content)
		contentView.addSubview(button)
		button.addSubview(chevron)
		NSLayoutConstraint.activate([
			button.topAnchor.constraint(equalTo: contentView.topAnchor),
			button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
			button.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
			chevron.trailingAnchor.constraint(equalTo: button.trailingAnchor),
			chevron.centerYAnchor.constraint(equalTo: button.centerYAnchor),
			content.topAnchor.constraint(equalTo: contentView.topAnchor),
			content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
			content.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			content.trailingAnchor.constraint(equalTo: chevron.leadingAnchor),
		])
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func prepareForReuse() {
		super.prepareForReuse()
		revision &+= 1
		menuPresentationChanged = nil
		button.menu = nil
	}

	private func applyContent(_ config: UIListContentConfiguration) {
		valueLeading?.isActive = false
		content.configuration = config
		let leading = content.secondaryTextLayoutGuide?.leadingAnchor ?? button.chevron.leadingAnchor
		valueLeading = button.leadingAnchor.constraint(equalTo: leading)
		valueLeading?.isActive = true
	}

	func displaySelection(_ value: String) {
		guard var config = content.configuration as? UIListContentConfiguration else { return }
		config.secondaryText = value
		applyContent(config)
		button.accessibilityValue = value
	}

	static func content(title: String, symbol: String? = nil, tint: UIColor = .secondaryLabel,
						value: String?) -> UIListContentConfiguration {
		var config = UIListContentConfiguration.valueCell()
		config.text = title
		config.textProperties.numberOfLines = 0
		config.image = symbol.flatMap { UIImage(systemName: $0) }
		config.imageProperties.tintColor = tint
		if config.image != nil { config.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 0) }
		config.directionalLayoutMargins.trailing = 8
		config.secondaryText = value
		return config
	}

	func configure(
		title: String, symbol: String, tint: UIColor, value: String, actions: [UIAction], enabled: Bool = true
	) {
		revision &+= 1
		menuPresentationChanged = nil
		let config = Self.content(title: title, symbol: symbol, tint: tint, value: value)
		configure(config, actions: actions, enabled: enabled)
	}

	func configure(
		_ config: UIListContentConfiguration, choices: [SettingsMenuChoice], updates: SettingsMenuUpdates,
		enabled: Bool = true, identifier: String? = nil, order: UIContextMenuConfiguration.ElementOrder = .automatic,
		select: @escaping (SettingsMenuChoice) -> Bool
	) {
		revision &+= 1
		menuPresentationChanged = updates.presentationChanged
		let actions = choices.map { choice in
			UIAction(title: choice.label, attributes: choice.enabled ? [] : .disabled,
					 state: choice.selected ? .on : .off) { [weak self, revision] _ in
				// UIKit can retain an action longer than its row. The page validates the edit,
				// and a cell already rebound to another menu must ignore the old action.
				if let self, self.revision != revision { return }
				guard enabled, choice.enabled, select(choice) else { return }
				if self?.revision == revision { self?.displaySelection(choice.label) }
			}
		}
		configure(config, actions: actions, enabled: enabled, identifier: identifier, order: order)
	}

	private func configure(
		_ config: UIListContentConfiguration, actions: [UIAction], enabled: Bool,
		identifier: String? = nil, order: UIContextMenuConfiguration.ElementOrder = .automatic
	) {
		applyContent(config)
		content.alpha = enabled ? 1 : 0.5
		button.preferredMenuElementOrder = order
		button.accessibilityIdentifier = identifier
		button.accessibilityLabel = config.text
		button.accessibilityValue = config.secondaryText
		button.isEnabled = enabled
		button.menu = UIMenu(options: .singleSelection, children: actions)
	}
}
