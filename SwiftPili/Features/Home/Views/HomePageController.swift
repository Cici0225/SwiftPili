import UIKit

struct HomeChannelSelection: Equatable {
	private(set) var selected: HomeSection
	private(set) var recent: [HomeSection]

	init(visible: [HomeSection]) {
		selected = visible.first ?? .recommend
		recent = [selected]
	}

	mutating func select(_ section: HomeSection) {
		guard section != selected else { return }
		selected = section
		recent.removeAll { $0 == section }
		recent.append(section)
		if recent.count > 3, let index = recent.firstIndex(where: { $0 != .recommend }) {
			recent.remove(at: index)
		}
	}

	mutating func reconcile(visible: [HomeSection]) {
		if !visible.contains(selected) { select(visible.first ?? .recommend) }
		recent.removeAll { $0 != selected && !visible.contains($0) }
	}
}

struct HomePageHeader: Equatable {
	let visible: [HomeSection]
	let regular: Bool
	let loggedIn: Bool
	let badge: String?
	var avatarURL: String? = nil
	var reduceTransparency = false
	var theme: AccentTheme? = nil
	var scope: AccentScope = .controls
}

@MainActor
final class HomePageController: UIViewController, UIKitCollectionControllable {
	private let model: HomeViewModel
	private let observation: HomePageObservation?
	private let openMine: () -> Void
	private let openVideo: (VideoRouteTarget) -> Void
	private let navigate: (Route) -> Void
	private let playAll: (String, [PlaylistQueueEntry]) -> Void
	private let tabs = PillBarView<HomeSection>()
	private let trailing = PageTrailingButton()
	private lazy var avatarButton = makeAvatarButton()
	private lazy var header = UIStackView(arrangedSubviews: [avatarButton, tabs])
	private lazy var tabHeight = tabs.heightAnchor.constraint(equalToConstant: 44)
	private let content = UIView()
	private let swipeSwitcher = HorizontalSwipeSwitcher()
	private var hostEnvironment: UIKitHostEnvironment?
	private var environment = UIKitHostEnvironment()
	private var state: HomePageHeader?
	private var layout: HomeLayoutMode = .grid
	private var showsHero = true
	private var pages: [HomeSection: any UIKitCollectionControllable] = [:]
	private var closed = false
	private(set) var selection: HomeChannelSelection
	private(set) var recommendation: HomeVideoFeedController?

	convenience init(coordinator: AppCoordinator) {
		let observation = HomePageObservation(coordinator: coordinator)
		self.init(model: HomeViewModel(), selection: .init(visible: observation.channels.visibleSections),
				  observation: observation, openMessages: { coordinator.navigate(to: .minePage) },
				  openVideo: { coordinator.navigateToVideo($0) },
				  navigate: { coordinator.navigate(to: $0) },
				  playAll: { name, entries in
					  _ = PlaylistQueueLauncher.shared.launch(playlistName: name, entries: entries, coordinator: coordinator)
				  })
	}

	// The external label stays `openMessages` for existing call sites; the
	// header avatar now opens Mine (unread messages live behind it).
	init(model: HomeViewModel, selection: HomeChannelSelection, observation: HomePageObservation? = nil,
		 openMessages openMine: @escaping () -> Void, openVideo: @escaping (VideoRouteTarget) -> Void,
		 navigate: @escaping (Route) -> Void, playAll: @escaping (String, [PlaylistQueueEntry]) -> Void) {
		self.model = model
		self.observation = observation
		self.selection = selection
		self.openMine = openMine
		self.openVideo = openVideo
		self.navigate = navigate
		self.playAll = playAll
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private var headerTop: NSLayoutConstraint?
	private var pageInset = AppSpacing.inset

	override func viewWillLayoutSubviews() {
		super.viewWillLayoutSubviews()
		let margin = FeedColumnPolicy.feedMargin(for: view.safeAreaLayoutGuide.layoutFrame.width,
												 divided: view.activeVerticalDivision != nil)
		if pageInset != margin {
			pageInset = margin
			renderHeader()
		}
		let offset = max(0, view.phoneHeaderClearance)
		if headerTop?.constant != offset { headerTop?.constant = offset }
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground
		view.trackDivisionLayout()
		header.alignment = .center
		header.spacing = AppSpacing.m
		header.isLayoutMarginsRelativeArrangement = true
		header.insetsLayoutMarginsFromSafeArea = false
		for child in [header, content] {
			child.translatesAutoresizingMaskIntoConstraints = false
			view.addSubview(child)
		}
		let safe = view.safeAreaLayoutGuide
		let top = header.topAnchor.constraint(equalTo: safe.topAnchor)
		headerTop = top
		NSLayoutConstraint.activate([
			tabHeight,
			// The channel bar owns its height. A child's empty-state fitting
			// size must never grow the header and collapse the feed below it.
			header.layoutMarginsGuide.heightAnchor.constraint(equalTo: tabs.heightAnchor),
			header.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
			header.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
			top,
			content.topAnchor.constraint(equalTo: header.bottomAnchor),
			content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
		])
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
			(page: HomePageController, _) in page.renderHeader()
		}
		registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (page: HomePageController, _) in
			page.syncInputs()
		}
		swipeSwitcher.onDragChanged = { [weak self] translation in
			self?.applySwipeDrag(translation)
		}
		swipeSwitcher.onDragEnded = { [weak self] translation, velocity in
			self?.finishSwipeDrag(translation: translation, velocity: velocity)
		}
		swipeSwitcher.install(on: content)
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		syncInputs()
		syncNavigationItem()
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		recommendation?.presentFailure()
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		guard !closed else { return }
		guard let observation else {
			self.environment = environment
			updatePages()
			return
		}
		let first = hostEnvironment == nil
		hostEnvironment = environment
		if first {
			observation.start { [weak self] in self?.syncInputs() }
			loadViewIfNeeded()
		}
		syncInputs()
	}

	private func syncInputs() {
		guard !closed, let observation, var host = hostEnvironment else { return }
		// The scene remounts its root for a new account. Never reactivate the outgoing lists.
		guard observation.currentAccount else { tearDown(); return }
		let input = observation.snapshot(regular: ShellNavigationPolicy.showsSidebar(
			isPad: DeviceCapability.supportsSidebarNavigation, isRegularWidth: traitCollection.horizontalSizeClass == .regular
		))
		host.isTabSelected = host.isTabSelected && input.selected
		let changed = host.isTabSelected != environment.isTabSelected || host.isActive != environment.isActive
			|| host.scrollToTopTick != environment.scrollToTopTick || host.refreshTick != environment.refreshTick
			|| host.bottomSafeAreaInset != environment.bottomSafeAreaInset
			|| host.keyboardDismissMode != environment.keyboardDismissMode
		environment = host
		update(header: input.header, layout: input.layout, showsHero: input.showsHero, hostChanged: changed)
	}

	func update(header next: HomePageHeader, layout: HomeLayoutMode, showsHero: Bool = true, hostChanged: Bool = false) {
		guard !closed else { return }
		loadViewIfNeeded()
		let channelsChanged = state?.visible != next.visible
		let layoutChanged = self.layout != layout || self.showsHero != showsHero
		self.showsHero = showsHero
		self.layout = layout
		if state != next {
			state = next
			if channelsChanged { selection.reconcile(visible: next.visible) }
			renderHeader()
		}
		if channelsChanged || layoutChanged || hostChanged {
			updatePages()
		}
	}

	func select(_ section: HomeSection) {
		guard !closed, state?.visible.contains(section) == true, selection.selected != section else { return }
		selection.select(section)
		if !UIAccessibility.isReduceMotionEnabled {
			let fade = CATransition()
			fade.type = .fade
			fade.duration = 0.16
			content.layer.add(fade, forKey: "homeChannel")
		}
		renderHeader()
		updatePages()
	}

	// MARK: - Follow-finger paging (feedback 12)

	private func swipeNeighbor(direction: Int) -> HomeSection? {
		guard let visible = state?.visible,
			  let index = visible.firstIndex(of: selection.selected) else { return nil }
		let next = index + direction
		return visible.indices.contains(next) ? visible[next] : nil
	}

	private func applySwipeDrag(_ translation: CGFloat) {
		let width = max(content.bounds.width, 1)
		let direction = translation < 0 ? 1 : -1
		let hasNeighbor = swipeNeighbor(direction: direction) != nil
		// Rubber-band at the first/last channel, follow the finger otherwise.
		let offset = hasNeighbor ? max(-width, min(width, translation)) : translation * 0.35
		if hasNeighbor, let neighbor = swipeNeighbor(direction: direction), pages[neighbor] == nil {
			ensurePage(neighbor)
		}
		pages[selection.selected]?.view.transform = CGAffineTransform(translationX: offset, y: 0)
		for (key, page) in pages where key != selection.selected {
			if key == swipeNeighbor(direction: direction), hasNeighbor {
				page.view.isHidden = false
				page.view.transform = CGAffineTransform(
					translationX: CGFloat(direction) * width + offset, y: 0)
			} else {
				page.view.isHidden = true
				page.view.transform = .identity
			}
		}
	}

	private func finishSwipeDrag(translation: CGFloat, velocity: CGFloat) {
		let width = max(content.bounds.width, 1)
		// Same native paging decision as the user page: project the
		// flick landing point, commit past half a page.
		let projected = translation + velocity * 0.18
		let direction = projected < 0 ? 1 : -1
		let commit = abs(projected) > width * 0.5
			&& swipeNeighbor(direction: direction) != nil
		let target = commit ? swipeNeighbor(direction: direction) : nil
		let currentOffset = pages[selection.selected]?.view.transform.tx ?? 0
		let endOffset = commit ? -CGFloat(direction) * width : 0
		let remaining = abs(endOffset - currentOffset)
		let duration = UIAccessibility.isReduceMotionEnabled ? 0
			: min(0.5, max(0.22, remaining / max(abs(velocity), 650)))
		let springVelocity = remaining > 1 && (endOffset - currentOffset) * velocity > 0
			? min(abs(velocity) / remaining, 3) : 0
		UIView.animate(
			withDuration: duration, delay: 0,
			usingSpringWithDamping: 1, initialSpringVelocity: springVelocity,
			options: [.beginFromCurrentState, .allowUserInteraction]
		) {
			self.pages[self.selection.selected]?.view.transform =
				CGAffineTransform(translationX: endOffset, y: 0)
			if let target, let neighbor = self.pages[target] {
				neighbor.view.isHidden = false
				neighbor.view.transform = CGAffineTransform(
					translationX: CGFloat(direction) * width + endOffset, y: 0)
			}
			_ = currentOffset
		} completion: { [weak self] _ in
			guard let self else { return }
			for page in pages.values { page.view.transform = .identity }
			if let target {
				// select() adds a fade; the paging slide already covered it.
				selection.select(target)
				renderHeader()
				updatePages()
			} else {
				updatePages()
			}
		}
	}

	private func renderHeader() {
		guard !closed, let state else { return }
		let regular = state.regular
		let inset = regular ? AppSpacing.xs : 0
		tabs.configure(entries: state.visible.map { .init(id: $0, title: $0.title) }, selection: selection.selected,
					   style: .sectionTabs, horizontalInset: regular ? pageInset : 0, verticalInset: inset) {
			[weak self] section in self?.select(section)
		}
		tabHeight.constant = tabs.intrinsicBarHeight(for: .sectionTabs, verticalInset: inset)
		header.directionalLayoutMargins = regular ? .zero : .init(top: AppSpacing.xs, leading: pageInset,
																 bottom: AppSpacing.xs, trailing: pageInset)
		// Sidebar (regular) already carries the profile avatar in its header
		// and top bar; the inline avatar is the compact header's entry.
		avatarButton.isHidden = regular
		avatarButton.update(avatarURL: state.loggedIn ? state.avatarURL : nil,
							badge: state.loggedIn ? state.badge : nil)
		syncNavigationItem()
	}

	func syncNavigationItem() {
		guard !closed else { return }
		// No trailing bell anymore; keep clearing any stale navigation item.
		trailing.update(nil, from: self)
	}

	private func makeAvatarButton() -> HomeAvatarButton {
		let button = HomeAvatarButton()
		button.addAction(UIAction { [weak self] _ in
			guard let self, !closed, let state, !state.regular,
				  environment.isActive, environment.isTabSelected else { return }
			if let observation {
				guard observation.currentAccount, observation.coordinator.selectedTab == .home else { return }
			}
			openMine()
		}, for: .touchUpInside)
		return button
	}

	private func ensurePage(_ section: HomeSection) {
		guard pages[section] == nil else { return }
		let page: any UIKitCollectionControllable
		switch section {
		case .recommend:
			let controller = HomeVideoFeedController(model: model, openVideo: openVideo)
			recommendation = controller
			page = controller.list
		case .popular, .ranking:
			page = HomeChartsPageController(model: model, ranking: section == .ranking, openVideo: openVideo, playAll: playAll)
		case .anime, .movies:
			page = HomePGCPageController(model: model, indexType: section == .anime ? 1 : 2, navigate: navigate)
		case .live:
			let navigate = navigate
			let controller = LiveListPageController(
				model: LiveListViewModel(), isLoggedIn: { AuthManager.shared.isLoggedIn }
			) { room, zoom in navigate(.liveRoom(room, zoom: zoom)) }
			controller.isEmbedded = true
			page = controller
		case .partition:
			page = HomePartitionPageController(model: model, openVideo: openVideo, playAll: playAll)
		}
		pages[section] = page
		addChild(page)
		let child: UIView = page.view
		child.translatesAutoresizingMaskIntoConstraints = false
		content.addSubview(child)
		NSLayoutConstraint.activate([
			child.topAnchor.constraint(equalTo: content.topAnchor),
			child.bottomAnchor.constraint(equalTo: content.bottomAnchor),
			child.leadingAnchor.constraint(equalTo: content.leadingAnchor),
			child.trailingAnchor.constraint(equalTo: content.trailingAnchor),
		])
		page.didMove(toParent: self)
		var host = environment
		host.isActive = false
		page.applyHostEnvironment(host)
	}

	private func updatePages() {
		guard state != nil else { return }
		for key in pages.keys.filter({ !selection.recent.contains($0) }) { removePage(key) }
		let selected = selection.selected
		if pages[selected] == nil {
			let page: any UIKitCollectionControllable
			switch selected {
			case .recommend:
				let controller = HomeVideoFeedController(model: model, openVideo: openVideo)
				recommendation = controller
				page = controller.list
			case .popular, .ranking:
				page = HomeChartsPageController(model: model, ranking: selected == .ranking, openVideo: openVideo, playAll: playAll)
			case .anime, .movies:
				page = HomePGCPageController(model: model, indexType: selected == .anime ? 1 : 2, navigate: navigate)
			case .live:
				let navigate = navigate
				let controller = LiveListPageController(
					model: LiveListViewModel(), isLoggedIn: { AuthManager.shared.isLoggedIn }
				) { room, zoom in navigate(.liveRoom(room, zoom: zoom)) }
				controller.isEmbedded = true
				page = controller
			case .partition:
				page = HomePartitionPageController(model: model, openVideo: openVideo, playAll: playAll)
			}
			pages[selected] = page
			addChild(page)
			let child: UIView = page.view
			child.translatesAutoresizingMaskIntoConstraints = false
			content.addSubview(child)
			NSLayoutConstraint.activate([
				child.topAnchor.constraint(equalTo: content.topAnchor),
				child.bottomAnchor.constraint(equalTo: content.bottomAnchor),
				child.leadingAnchor.constraint(equalTo: content.leadingAnchor),
				child.trailingAnchor.constraint(equalTo: content.trailingAnchor),
			])
			page.didMove(toParent: self)
		}
		for (key, page) in pages {
			var host = environment
			host.isActive = host.isActive && key == selected
			page.view.isHidden = key != selected
			page.view.accessibilityElementsHidden = key != selected
			if key == .recommend {
				recommendation?.update(environment: host, layout: layout, showsHero: showsHero)
			} else if let charts = page as? HomeChartsPageController {
				charts.update(environment: host, layout: layout, showsHero: showsHero)
			} else if let partition = page as? HomePartitionPageController {
				partition.update(environment: host, layout: layout, showsHero: showsHero)
			} else {
				page.applyHostEnvironment(host)
				if key == selected, let live = page as? LiveListPageController {
					live.embeddedDidBecomeVisible()
				}
			}
		}
		registerBottomContentScrollView(in: content)
	}

	private func removePage(_ key: HomeSection) {
		guard let page = pages.removeValue(forKey: key) else { return }
		page.willMove(toParent: nil)
		if key == .recommend {
			recommendation?.tearDown()
			recommendation = nil
		} else {
			page.tearDown()
		}
		page.view.removeFromSuperview()
		page.removeFromParent()
	}

	func tearDown() {
		guard !closed else { return }
		closed = true
		observation?.stop()
		hostEnvironment = nil
		trailing.update(nil, from: self)
		for key in Array(pages.keys) { removePage(key) }
	}
}

/// Compact home header avatar: opens Mine, carries the unread badge that
/// used to sit on the messages bell. 36pt visual inside a 44pt hit target.
private final class HomeAvatarButton: UIButton {
	private let avatar = UIImageView()
	private let badge = UILabel()
	private var request: UIKitCoverPipeline.CoverRequest?
	private var source: String?

	init() {
		super.init(frame: .zero)
		accessibilityLabel = String(localized: "Mine")
		avatar.clipsToBounds = true
		avatar.layer.cornerRadius = 18
		avatar.tintColor = .secondaryLabel
		avatar.backgroundColor = .secondarySystemBackground
		avatar.isAccessibilityElement = false
		avatar.isUserInteractionEnabled = false
		avatar.translatesAutoresizingMaskIntoConstraints = false
		addSubview(avatar)
		badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
		badge.textColor = .white
		badge.textAlignment = .center
		badge.backgroundColor = .systemRed
		badge.layer.cornerRadius = 8
		badge.clipsToBounds = true
		badge.isAccessibilityElement = false
		badge.isUserInteractionEnabled = false
		badge.isHidden = true
		badge.translatesAutoresizingMaskIntoConstraints = false
		addSubview(badge)
		let width = widthAnchor.constraint(equalToConstant: 44)
		width.priority = .defaultHigh
		NSLayoutConstraint.activate([
			width, heightAnchor.constraint(equalToConstant: 44),
			avatar.widthAnchor.constraint(equalToConstant: 36),
			avatar.heightAnchor.constraint(equalToConstant: 36),
			avatar.centerXAnchor.constraint(equalTo: centerXAnchor),
			avatar.centerYAnchor.constraint(equalTo: centerYAnchor),
			badge.heightAnchor.constraint(equalToConstant: 16),
			badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),
			badge.trailingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 4),
			badge.topAnchor.constraint(equalTo: avatar.topAnchor, constant: -3),
		])
		registerForTraitChanges([UITraitDisplayScale.self, UITraitUserInterfaceStyle.self]) {
			(button: HomeAvatarButton, _) in button.reloadAvatar()
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func update(avatarURL: String?, badge text: String?) {
		source = avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines)
		reloadAvatar()
		let text = text.flatMap { $0.isEmpty || $0 == "0" ? nil : $0 }
		accessibilityValue = text
		badge.text = text.map { " \($0) " }
		badge.isHidden = text == nil
		bringSubviewToFront(badge)
	}

	private func reloadAvatar() {
		let fallback = UIImage(systemName: "person.crop.circle.fill")
		let next = UIKitCoverPipeline.avatarRequest(urlString: source, pointSize: 36,
													scale: traitCollection.displayScale)
		avatar.layer.borderWidth = next.url != nil ? 0.5 : 0
		avatar.layer.borderColor = UIColor.label.withAlphaComponent(0.1)
			.resolvedColor(with: traitCollection).cgColor
		guard request != next else { return }
		UIKitCoverPipeline.apply(to: avatar, request: next, activeRequest: &request,
								 placeholderImage: fallback, setsDefaultBackground: false) {
			[weak self] state in
			guard case .failed = state, let self else { return }
			self.avatar.image = fallback
		}
	}
}
