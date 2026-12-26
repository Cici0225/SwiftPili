import Observation
import UIKit

@MainActor
final class HomeChartsPageController: UIViewController, UIKitCollectionControllable {
	private struct HeaderState: Equatable {
		let selected: HomeVideoFeed
		let rankingPartition: HomeRankingPartition?
		let weeklyIssues: [PopularSeriesIssue]
		let weeklyConfigNumber: Int?
		let selectedWeeklyIssueNumber: Int?
		let hasWeeklyItems: Bool
		let hasClassicsItems: Bool
		let contentSize: UIContentSizeCategory
	}

	private let model: HomeViewModel
	private let openVideo: (VideoRouteTarget) -> Void
	private let playAll: (String, [PlaylistQueueEntry]) -> Void
	private let tabs = PillBarView<HomeVideoFeed>()
	private let menu = UIButton(type: .system)
	private let play = UIButton(type: .system)
	private let content = UIView()
	private lazy var tabHeight = tabs.heightAnchor.constraint(equalToConstant: 38)
	private lazy var tabWidth = tabs.widthAnchor.constraint(equalToConstant: 1)
	private var environment = UIKitHostEnvironment(isActive: false)
	private var layout: HomeLayoutMode = .grid
	private var showsHero = true
	private var lists: [HomeVideoFeed: HomeVideoFeedController] = [:]
	private var selectionTask: Task<Void, Never>?
	private var renderedHeader: HeaderState?
	private var closed = false
	private(set) var selected: HomeVideoFeed
	private static let popularTabs: [HomeVideoFeed] = [.popular, .weekly, .classics]

	init(model: HomeViewModel, ranking: Bool, openVideo: @escaping (VideoRouteTarget) -> Void,
		 playAll: @escaping (String, [PlaylistQueueEntry]) -> Void) {
		self.model = model
		self.selected = ranking ? .ranking : .popular
		self.openVideo = openVideo
		self.playAll = playAll
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground
		view.trackDivisionLayout()
		header.spacing = AppSpacing.element
		header.alignment = .center
		header.isLayoutMarginsRelativeArrangement = true
		let inset = UIKitFeedLayoutMetrics.horizontalInset
		header.directionalLayoutMargins = .init(top: 2, leading: inset, bottom: 2, trailing: inset)
		menu.showsMenuAsPrimaryAction = true
		menu.setContentHuggingPriority(.required, for: .horizontal)
		menu.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
		if selected == .ranking {
			let label = UILabel()
			label.text = "TOP 100"
			label.textColor = .secondaryLabel
			label.font = .preferredFont(forTextStyle: .caption1)
			label.adjustsFontForContentSizeCategory = true
			label.setContentCompressionResistancePriority(.init(751), for: .horizontal)
			header.addArrangedSubview(menu)
			header.addArrangedSubview(label)
		} else {
			header.addArrangedSubview(tabs)
			header.addArrangedSubview(menu)
			header.addArrangedSubview(play)
			tabWidth.priority = .init(749)
			NSLayoutConstraint.activate([tabWidth, tabHeight])
			play.setImage(UIImage(systemName: "play.circle"), for: .normal)
			play.accessibilityLabel = String(localized: "Play All")
			play.tintColor = .biliAccent
			play.addAction(UIAction { [weak self] _ in self?.playSelection() }, for: .touchUpInside)
			let width = play.widthAnchor.constraint(equalToConstant: 44)
			width.priority = UILayoutPriority(999)
			width.isActive = true
			play.heightAnchor.constraint(equalToConstant: 44).isActive = true
			menu.widthAnchor.constraint(lessThanOrEqualTo: header.layoutMarginsGuide.widthAnchor, multiplier: 0.4).isActive = true
		}
		let spacer = UIView()
		header.addArrangedSubview(spacer)
		spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
		let stack = UIStackView(arrangedSubviews: [header, content])
		stack.axis = .vertical
		stack.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(stack)
		let compactHeight = header.heightAnchor.constraint(equalToConstant: 48)
		compactHeight.priority = .defaultLow
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: view.topAnchor), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: view.leadingAnchor), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			header.heightAnchor.constraint(greaterThanOrEqualToConstant: 48), compactHeight,
		])
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: HomeChartsPageController, _) in
			page.renderHeader()
		}
		observeHeader()
	}

	private let header = UIStackView()

	override func viewWillLayoutSubviews() {
		super.viewWillLayoutSubviews()
		header.setFeedMargins(FeedColumnPolicy.feedMargin(for: view.safeAreaLayoutGuide.layoutFrame.width,
														 divided: view.activeVerticalDivision != nil))
	}

	private func updateTabs() {
		tabs.configure(
			entries: Self.popularTabs.map { .init(id: $0, title: $0 == .popular ? String(localized: "All Popular") : $0.title) },
			selection: selected, style: .sectionTabs, horizontalInset: 0, verticalInset: 0
		) { [weak self] feed in self?.select(feed) }
		tabHeight.constant = tabs.intrinsicBarHeight(for: .sectionTabs, verticalInset: 0, compatibleWith: traitCollection)
		tabWidth.constant = tabs.idealContentWidth
	}

	private var active: Bool { !closed && environment.isActive && environment.isTabSelected }

	private func observeHeader() {
		guard !closed else { return }
		withObservationTracking {
			if selected != .ranking {
				_ = model.weeklyItems
				_ = model.classicsItems
				_ = model.weeklyConfig
				_ = model.weeklyIssues
				_ = model.selectedWeeklyIssueNumber
			} else {
				_ = model.selectedRankingPartition
			}
		} onChange: { [weak self] in
			Task { @MainActor in self?.observeHeader() }
		}
		if active { renderHeader() }
	}

	private var issue: PopularSeriesIssue? {
		guard let number = model.selectedWeeklyIssueNumber else { return model.weeklyIssues.first }
		return model.weeklyIssues.first { $0.number == number }
	}

	private var issueTitle: String {
		(issue?.number ?? model.weeklyConfig?.number).map(PopularSeriesIssue.localizedIssueNumber) ?? HomeVideoFeed.weekly.title
	}

	// Feed pages change the observed item arrays; the header only depends on whether they are empty.
	private var headerState: HeaderState {
		let ranking = selected == .ranking
		return HeaderState(
			selected: selected,
			rankingPartition: ranking ? model.selectedRankingPartition : nil,
			weeklyIssues: ranking ? [] : model.weeklyIssues,
			weeklyConfigNumber: ranking ? nil : model.weeklyConfig?.number,
			selectedWeeklyIssueNumber: ranking ? nil : model.selectedWeeklyIssueNumber,
			hasWeeklyItems: !ranking && !model.weeklyItems.isEmpty,
			hasClassicsItems: !ranking && !model.classicsItems.isEmpty,
			contentSize: traitCollection.preferredContentSizeCategory
		)
	}

	private func renderHeader() {
		guard !closed else { return }
		let state = headerState
		guard state != renderedHeader else { return }
		renderedHeader = state
		var config = UIButton.Configuration.plain()
		config.image = UIImage(systemName: "chevron.down")
		config.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
		config.imagePlacement = .trailing
		config.imagePadding = 4
		config.baseForegroundColor = .secondaryLabel
		config.titleLineBreakMode = .byTruncatingTail
		config.contentInsets = .init(top: 8, leading: 0, bottom: 8, trailing: 2)
		let menuFont = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection)
		config.titleTextAttributesTransformer = .init { incoming in
			var attributes = incoming
			attributes.font = menuFont
			return attributes
		}
		if selected == .ranking {
			let current = model.selectedRankingPartition
			config.background.backgroundColor = .secondarySystemFill
			config.cornerStyle = .capsule
			config.contentInsets = .init(top: 8, leading: 14, bottom: 8, trailing: 12)
			config.baseForegroundColor = .label
			config.title = current.label
			if current != .all { config.baseForegroundColor = .biliAccent }
			menu.menu = UIMenu(children: HomeRankingPartition.allCases.map { partition in
				UIAction(title: partition.label, state: current == partition ? .on : .off) { [weak self] _ in
					guard let self, active, partition != model.selectedRankingPartition else { return }
					UISelectionFeedbackGenerator().selectionChanged()
					selectionTask?.cancel()
					selectionTask = Task { [model] in await model.selectRankingPartition(partition) }
				}
			})
		} else {
			updateTabs()
			play.isHidden = selected == .weekly ? model.weeklyItems.isEmpty : selected != .classics || model.classicsItems.isEmpty
			play.accessibilityIdentifier = selected == .weekly ? "weeklySeries.playAll" : "mustWatchClassics.playAll"
			menu.isHidden = selected != .weekly || (model.weeklyIssues.isEmpty && model.weeklyConfig?.number == nil)
			guard !menu.isHidden else { menu.menu = nil; return }
			config.title = issueTitle
			menu.menu = UIMenu(children: model.weeklyIssues.map { item in
				let subject = item.subject.trimmingCharacters(in: .whitespacesAndNewlines)
				let title = item.formattedDisplayTitle + (subject.isEmpty ? "" : " • \(subject)")
				return UIAction(title: title, state: model.selectedWeeklyIssueNumber == item.number ? .on : .off) { [weak self] _ in
					guard let self, active, selected == .weekly else { return }
					selectionTask?.cancel()
					selectionTask = Task { [model] in _ = await model.selectWeeklyIssue(number: item.number) }
				}
			})
		}
		menu.configuration = config
	}

	private func playSelection() {
		guard active, selected == .weekly || selected == .classics else { return }
		let weekly = selected == .weekly
		let entries = HomeVideoFeed.playlist(weekly ? model.weeklyItems : model.classicsItems)
		guard !entries.isEmpty else { return }
		let title = model.classicsTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		playAll(weekly ? (issue?.formattedDisplayTitle ?? issueTitle) : (title.isEmpty ? selected.title : title), entries)
	}

	func select(_ feed: HomeVideoFeed) {
		guard active, selected != .ranking, selected != feed, Self.popularTabs.contains(feed) else { return }
		selected = feed
		renderHeader()
		updateLists()
	}

	func update(environment: UIKitHostEnvironment, layout: HomeLayoutMode, showsHero: Bool = true) {
		guard !closed else { return }
		let wasActive = active
		self.layout = layout
		self.showsHero = showsHero
		self.environment = environment
		loadViewIfNeeded()
		if active && !wasActive { renderHeader() }
		updateLists()
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		update(environment: environment, layout: layout, showsHero: showsHero)
	}

	private func updateLists() {
		if active && lists[selected] == nil {
			let feed = HomeVideoFeedController(feed: selected, model: model, openVideo: openVideo)
			lists[selected] = feed
			addChild(feed.list)
			let child = feed.list.view!
			child.translatesAutoresizingMaskIntoConstraints = false
			content.addSubview(child)
			NSLayoutConstraint.activate([
				child.topAnchor.constraint(equalTo: content.topAnchor), child.bottomAnchor.constraint(equalTo: content.bottomAnchor),
				child.leadingAnchor.constraint(equalTo: content.leadingAnchor), child.trailingAnchor.constraint(equalTo: content.trailingAnchor),
			])
			feed.list.didMove(toParent: self)
		}
		for (key, feed) in lists {
			var host = environment
			host.isActive = host.isActive && key == selected
			feed.list.view.isHidden = key != selected
			feed.update(environment: host, layout: layout, showsHero: showsHero)
		}
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		lists[selected]?.presentFailure()
	}

	func tearDown() {
		closed = true
		selectionTask?.cancel()
		for feed in lists.values {
			feed.tearDown()
			feed.list.willMove(toParent: nil)
			feed.list.view.removeFromSuperview()
			feed.list.removeFromParent()
		}
		lists.removeAll()
	}
}

// MARK: - Partition channel

/// Home「分区」channel: a grid of the ranking partitions (excluding the
/// all/original/rookie pseudo-partitions). Tapping one opens that
/// partition's video feed, reusing the ranking page — including its
/// partition menu — with the tapped partition selected in the shared
/// `HomeViewModel`, so the Ranking channel follows the same selection.
@MainActor
final class HomePartitionPageController: UIViewController, UIKitCollectionControllable {
	private let model: HomeViewModel
	private let openVideo: (VideoRouteTarget) -> Void
	private let playAll: (String, [PlaylistQueueEntry]) -> Void
	private let partitions = HomeRankingPartition.allCases.filter {
		$0 != .all && $0 != .original && $0 != .rookie
	}
	private let gridScroll = UIScrollView()
	private let feedContainer = UIView()
	private var feedPage: HomeChartsPageController?
	private var environment = UIKitHostEnvironment(isActive: false)
	private var layout: HomeLayoutMode = .grid
	private var showsHero = true
	private var showingFeed = false
	private var selectionTask: Task<Void, Never>?
	private var closed = false

	init(model: HomeViewModel, openVideo: @escaping (VideoRouteTarget) -> Void,
		 playAll: @escaping (String, [PlaylistQueueEntry]) -> Void) {
		self.model = model
		self.openVideo = openVideo
		self.playAll = playAll
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private var active: Bool { !closed && environment.isActive && environment.isTabSelected }

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground
		view.trackDivisionLayout()
		gridScroll.alwaysBounceVertical = true
		gridScroll.keyboardDismissMode = .onDrag
		let columns = 4
		let rows = UIStackView()
		rows.axis = .vertical
		rows.spacing = AppSpacing.m
		for start in stride(from: 0, to: partitions.count, by: columns) {
			let row = UIStackView()
			row.axis = .horizontal
			row.distribution = .fillEqually
			row.spacing = AppSpacing.m
			for partition in partitions[start..<min(start + columns, partitions.count)] {
				row.addArrangedSubview(makePartitionButton(partition))
			}
			// Pad a short last row so its buttons keep the grid column width.
			for _ in row.arrangedSubviews.count..<columns {
				row.addArrangedSubview(UIView())
			}
			rows.addArrangedSubview(row)
		}
		for child in [gridScroll, feedContainer] {
			child.translatesAutoresizingMaskIntoConstraints = false
			view.addSubview(child)
		}
		rows.translatesAutoresizingMaskIntoConstraints = false
		gridScroll.addSubview(rows)
		feedContainer.isHidden = true
		NSLayoutConstraint.activate([
			gridScroll.topAnchor.constraint(equalTo: view.topAnchor),
			gridScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			gridScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			gridScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			feedContainer.topAnchor.constraint(equalTo: view.topAnchor),
			feedContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			feedContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			feedContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			rows.topAnchor.constraint(equalTo: gridScroll.contentLayoutGuide.topAnchor,
									  constant: AppSpacing.l),
			rows.bottomAnchor.constraint(equalTo: gridScroll.contentLayoutGuide.bottomAnchor,
										 constant: -AppSpacing.l),
			rows.leadingAnchor.constraint(equalTo: gridScroll.frameLayoutGuide.leadingAnchor,
										  constant: AppSpacing.inset),
			rows.trailingAnchor.constraint(equalTo: gridScroll.frameLayoutGuide.trailingAnchor,
										   constant: -AppSpacing.inset),
		])
	}

	private func makePartitionButton(_ partition: HomeRankingPartition) -> UIButton {
		var config = UIButton.Configuration.filled()
		config.baseBackgroundColor = .secondarySystemFill
		config.baseForegroundColor = .label
		config.cornerStyle = .large
		config.title = partition.label
		config.titleAlignment = .center
		config.contentInsets = .init(top: AppSpacing.m, leading: AppSpacing.s,
									 bottom: AppSpacing.m, trailing: AppSpacing.s)
		let font = UIFont.preferredFont(forTextStyle: .subheadline)
		config.titleTextAttributesTransformer = .init { incoming in
			var attributes = incoming
			attributes.font = font
			return attributes
		}
		let button = UIButton(configuration: config)
		button.accessibilityLabel = partition.label
		button.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
		button.addAction(UIAction { [weak self] _ in self?.openPartition(partition) },
						 for: .touchUpInside)
		return button
	}

	private func openPartition(_ partition: HomeRankingPartition) {
		guard active else { return }
		UISelectionFeedbackGenerator().selectionChanged()
		ensureFeedPage()
		showingFeed = true
		applyVisibility()
		selectionTask?.cancel()
		selectionTask = Task { [model] in await model.selectRankingPartition(partition) }
		applyFeedEnvironment()
	}

	private func closeFeed() {
		guard active, showingFeed else { return }
		showingFeed = false
		applyVisibility()
		applyFeedEnvironment()
	}

	private func applyVisibility() {
		if !UIAccessibility.isReduceMotionEnabled {
			let fade = CATransition()
			fade.type = .fade
			fade.duration = 0.16
			view.layer.add(fade, forKey: "homePartition")
		}
		gridScroll.isHidden = showingFeed
		feedContainer.isHidden = !showingFeed
		// The visible scroller changed; refresh the parent's bottom
		// content-scroll registration so the tab bar tracks it.
		view.layoutIfNeeded()
		if let parent {
			parent.registerBottomContentScrollView(in: parent.view)
		}
	}

	private func ensureFeedPage() {
		guard feedPage == nil else { return }
		let page = HomeChartsPageController(model: model, ranking: true,
											openVideo: openVideo, playAll: playAll)
		feedPage = page
		addChild(page)
		let back = UIButton(type: .system)
		var config = UIButton.Configuration.plain()
		config.image = UIImage(systemName: "chevron.left")
		config.title = HomeSection.partition.title
		config.imagePadding = 2
		config.baseForegroundColor = .biliAccent
		config.contentInsets = .init(top: 8, leading: AppSpacing.inset, bottom: 8, trailing: 8)
		back.configuration = config
		back.accessibilityLabel = HomeSection.partition.title
		back.setContentHuggingPriority(.required, for: .horizontal)
		back.addAction(UIAction { [weak self] _ in self?.closeFeed() }, for: .touchUpInside)
		let backBar = UIStackView(arrangedSubviews: [back, UIView()])
		backBar.axis = .horizontal
		backBar.alignment = .center
		let stack = UIStackView(arrangedSubviews: [backBar, page.view])
		stack.axis = .vertical
		stack.translatesAutoresizingMaskIntoConstraints = false
		feedContainer.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: feedContainer.topAnchor),
			stack.bottomAnchor.constraint(equalTo: feedContainer.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: feedContainer.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: feedContainer.trailingAnchor),
			backBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
		])
		page.didMove(toParent: self)
	}

	func update(environment: UIKitHostEnvironment, layout: HomeLayoutMode, showsHero: Bool = true) {
		guard !closed else { return }
		self.layout = layout
		self.showsHero = showsHero
		self.environment = environment
		loadViewIfNeeded()
		gridScroll.contentInset.bottom = environment.bottomSafeAreaInset
		gridScroll.verticalScrollIndicatorInsets.bottom = environment.bottomSafeAreaInset
		applyFeedEnvironment()
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		update(environment: environment, layout: layout, showsHero: showsHero)
	}

	private func applyFeedEnvironment() {
		guard let feedPage else { return }
		var host = environment
		host.isActive = host.isActive && showingFeed
		feedPage.update(environment: host, layout: layout, showsHero: showsHero)
	}

	func tearDown() {
		closed = true
		selectionTask?.cancel()
		if let feedPage {
			feedPage.tearDown()
			feedPage.willMove(toParent: nil)
			feedPage.view.removeFromSuperview()
			feedPage.removeFromParent()
		}
		feedPage = nil
	}
}
