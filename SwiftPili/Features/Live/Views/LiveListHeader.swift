import UIKit

extension LiveSection {
	var parentID: Int? {
		if case .area(let parentID, _, _) = self { return parentID }
		return nil
	}
}

@MainActor
private final class TrailingEdgeFadeHost: UIView {
	private let edgeMask = CAGradientLayer()

	override init(frame: CGRect) {
		super.init(frame: frame)
		edgeMask.startPoint = CGPoint(x: 0, y: 0.5)
		edgeMask.endPoint = CGPoint(x: 1, y: 0.5)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		let width = bounds.width
		guard width > 0, bounds.height > 0 else {
			layer.mask = nil
			return
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		edgeMask.frame = bounds
		let fadeFraction = min(0.18, 20 / width)
		let opaque = UIColor.black.cgColor
		let clear = UIColor.clear.cgColor
		if effectiveUserInterfaceLayoutDirection == .rightToLeft {
			edgeMask.colors = [clear, opaque, opaque]
			edgeMask.locations = [0, NSNumber(value: Double(fadeFraction)), 1]
		} else {
			edgeMask.colors = [opaque, opaque, clear]
			edgeMask.locations = [0, NSNumber(value: Double(1 - fadeFraction)), 1]
		}
		if layer.mask !== edgeMask {
			layer.mask = edgeMask
		}
		CATransaction.commit()
	}
}

@MainActor
final class LiveListHeader: UIStackView {
	private let tabs = PillBarView<LiveSection>()
	private let tabsHost = TrailingEdgeFadeHost()
	private let paneSpacer = UIView()
	private lazy var tabWidth = tabsHost.widthAnchor.constraint(equalToConstant: 0)
	private let all = UIButton(type: .system)
	private let subArea = UIButton(type: .system)
	private let row = UIStackView()
	private lazy var height = tabsHost.heightAnchor.constraint(equalToConstant: 44)
	var onSelect: ((LiveSection) -> Void)?
	var onShowAreas: (() -> Void)?

	override init(frame: CGRect) {
		super.init(frame: frame)
		trackDivisionLayout()
		axis = .vertical
		spacing = 0
		isLayoutMarginsRelativeArrangement = true
		let inset = UIKitFeedLayoutMetrics.horizontalInset
		directionalLayoutMargins = .init(top: AppSpacing.xs, leading: inset, bottom: 0, trailing: inset)
		tabs.translatesAutoresizingMaskIntoConstraints = false
		tabsHost.addSubview(tabs)
		NSLayoutConstraint.activate([
			tabs.leadingAnchor.constraint(equalTo: tabsHost.leadingAnchor),
			tabs.trailingAnchor.constraint(equalTo: tabsHost.trailingAnchor),
			tabs.topAnchor.constraint(equalTo: tabsHost.topAnchor),
			tabs.bottomAnchor.constraint(equalTo: tabsHost.bottomAnchor),
		])
		paneSpacer.isHidden = true
		let primary = UIStackView(arrangedSubviews: [tabsHost, paneSpacer, all])
		primary.spacing = AppSpacing.m
		primary.alignment = .center
		all.setImage(UIImage(systemName: "square.grid.2x2"), for: .normal)
		all.tintColor = .label
		all.accessibilityIdentifier = "live.allAreas"
		all.accessibilityLabel = String(localized: "All Tags")
		all.addAction(UIAction { [weak self] _ in self?.onShowAreas?() }, for: .touchUpInside)
		let buttonWidth = all.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
		buttonWidth.priority = UILayoutPriority(999)
		NSLayoutConstraint.activate([height, buttonWidth, all.heightAnchor.constraint(equalToConstant: 44)])
		addArrangedSubview(primary)
		subArea.showsMenuAsPrimaryAction = true
		subArea.accessibilityIdentifier = "live.subArea"
		let menuHeight = subArea.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
		menuHeight.priority = UILayoutPriority(999)
		menuHeight.isActive = true
		subArea.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
		subArea.contentHorizontalAlignment = .leading
		subArea.setContentHuggingPriority(.required, for: .horizontal)
		row.addArrangedSubview(subArea)
		row.addArrangedSubview(UIView())
		addArrangedSubview(row)
	}

	required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		setFeedMargins(FeedColumnPolicy.feedMargin(for: bounds.width, divided: activeVerticalDivision != nil))
		let panes = LiveFeedCollectionViewController.Panes(
			bounds: bounds, division: activeVerticalDivision,
			rtl: effectiveUserInterfaceLayoutDirection == .rightToLeft
		)
		if let panes {
			if tabWidth.constant != panes.leading { tabWidth.constant = panes.leading }
			if !tabWidth.isActive {
				paneSpacer.isHidden = false
				tabWidth.isActive = true
				var cfg = UIButton.Configuration.tinted()
				cfg.image = UIImage(systemName: "square.grid.2x2")
				cfg.title = String(localized: "All Tags")
				cfg.imagePadding = 6
				cfg.cornerStyle = .capsule
				cfg.baseForegroundColor = .label
				cfg.baseBackgroundColor = .secondarySystemFill
				cfg.contentInsets = .init(top: 6, leading: 12, bottom: 6, trailing: 12)
				all.configuration = cfg
			}
		} else if tabWidth.isActive {
			tabWidth.isActive = false
			paneSpacer.isHidden = true
			all.configuration = nil
			all.setImage(UIImage(systemName: "square.grid.2x2"), for: .normal)
			all.tintColor = .label
		}
		super.layoutSubviews()
	}

	func configure(section: LiveSection, areas: [LiveParentArea], loggedIn: Bool) {
		var entries: [UIKitPillBar<LiveSection>.Entry] = [.init(id: .recommended, title: String(localized: "Recommended"))]
		if loggedIn { entries.append(.init(id: .follows, title: LiveSection.follows.title)) }
		entries += areas.map { .init(id: .area(parentID: $0.id, areaID: 0, name: $0.name), title: $0.name) }
		let parent = areas.first { $0.id == section.parentID }
		let active = parent.map { LiveSection.area(parentID: $0.id, areaID: 0, name: $0.name) } ?? section
		tabs.configure(entries: entries, selection: active, style: .sectionTabs, verticalInset: 0) { [weak self] in
			self?.choose($0)
		}
		height.constant = tabs.intrinsicBarHeight(for: .sectionTabs, verticalInset: 0)
		guard let parent, !parent.list.isEmpty, case .area(_, let id, _) = section else {
			row.isHidden = true
			subArea.menu = nil
			return
		}
		row.isHidden = false
		var config = UIButton.Configuration.plain()
		config.title = parent.list.first { $0.id == id }?.name ?? String(localized: "All")
		config.image = UIImage(systemName: "chevron.down")
		config.imagePlacement = .trailing
		config.imagePadding = 5
		config.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
		config.baseForegroundColor = id == 0 ? .secondaryLabel : .biliAccent
		config.contentInsets = .init(top: 9, leading: 2, bottom: 9, trailing: 2)
		config.titleTextAttributesTransformer = .init { incoming in
			var attributes = incoming
			attributes.font = UIFont.preferredFont(forTextStyle: .footnote)
			return attributes
		}
		subArea.configuration = config
		let options = [(0, String(localized: "All"))] + parent.list.map { ($0.id, $0.name) }
		subArea.menu = UIMenu(children: options.map { areaID, name in
			UIAction(title: name, state: id == areaID ? .on : .off) { [weak self] _ in
				guard areaID != id else { return }
				self?.choose(.area(parentID: parent.id, areaID: areaID, name: areaID == 0 ? parent.name : name))
			}
		})
	}

	private func choose(_ section: LiveSection) {
		UISelectionFeedbackGenerator().selectionChanged()
		onSelect?(section)
	}
}
