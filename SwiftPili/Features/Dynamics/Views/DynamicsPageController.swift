import UIKit

struct DynamicsPageAccount: Hashable {
	let loggedIn: Bool
	let generation: UUID
	let revision: UInt64

	@MainActor static func capture() -> Self {
		Self(loggedIn: AuthManager.shared.isLoggedIn, generation: AuthManager.shared.sessionGeneration,
			 revision: AccountManager.shared.identityRevision)
	}

	@MainActor var isCurrent: Bool { loggedIn && self == .capture() }
}

struct DynamicsPageHeader {
	static func inlineCompose(idiom: UIUserInterfaceIdiom, regular: Bool) -> Bool {
		idiom == .phone || !regular
	}

	let activeTab: DynamicsPrimaryTab
	let showsCompose: Bool
	let tags: [RelationTag]
	let selectedTag: RelationTag?
	let loading: Bool
	var showsSort = false
	var sortOrder: DynamicsUpSortOrder = .updatesFirst
	let onSelectTab: (DynamicsPrimaryTab) -> Void
	let onSelectGroup: (RelationTag?) -> Void
	var onSelectSort: (DynamicsUpSortOrder) -> Void = { _ in }
	var onCompose: () -> Void = {}
}

/// One author page in the All-tab pager (all-authors first, then recent
/// people in rail order). Neighbor pages carry cached snapshots so they
/// show real content while being dragged in.
struct DynamicsAuthorPageContent {
	let mid: Int?
	let snapshot: DynamicsFeedSnapshot
	let actions: DynamicsFeedCollectionActions
	let onOpenURL: (URL) -> Void
}

/// Everything below the tab header for one render: the fixed people rail
/// plus either the author pager (All tab, logged in) or a single feed
/// (category tabs and the logged-out All tab).
struct DynamicsPageContent {
	var rail: DynamicsPeopleHeaderState?
	var railActions: UIKitDynamicsPeopleHeaderActions?
	var authorPages: [DynamicsAuthorPageContent]?
	var currentAuthorIndex: Int = 0
	/// Fired when the pager settles on a different author page; the session
	/// selects that author (loading it if it was only a placeholder).
	var onAuthorPageSettled: ((Int?) -> Void)?
	var singleSnapshot: DynamicsFeedSnapshot?
	var singleActions: DynamicsFeedCollectionActions?
	var singleOnOpenURL: ((URL) -> Void)?
	var interactionStore: MomentInteractionStore?
}

@MainActor
final class DynamicsPageController: UIViewController, UIKitCollectionControllable, UIScrollViewDelegate {
	private enum AuthorKey: Hashable {
		case all
		case person(Int)

		init(mid: Int?) { self = mid.map(AuthorKey.person) ?? .all }
		var mid: Int? {
			if case .person(let mid) = self { return mid }
			return nil
		}
	}

	private var session: DynamicsPageSession?
	private let header = DynamicsHeaderView()
	private let railHost = UIKitDynamicsPeopleHeaderView()
	private let contentArea = UIView()
	/// Native paging scroll view: one full-width author list per page, so
	/// horizontal drags follow the finger and snap on release. The avatar
	/// rail lives above it (outside the pager) and never moves.
	private let pager = UIScrollView()
	private var lastHeader: DynamicsPageHeader?
	private var feeds: [DynamicsPrimaryTab: DynamicsFeedCollectionViewController] = [:]
	private var authorFeeds: [AuthorKey: DynamicsFeedCollectionViewController] = [:]
	private var authorContents: [AuthorKey: DynamicsAuthorPageContent] = [:]
	private var authorSequence: [Int?] = []
	private var currentAuthorIndex = 0
	private var displayedAuthorIndex = 0
	private var pagerMode = false
	private var onAuthorPageSettled: ((Int?) -> Void)?
	private var pendingAuthorContent: DynamicsPageContent?
	private var interactionStore: MomentInteractionStore?
	private var lastRailState: DynamicsPeopleHeaderState?
	private var lastRailActions: UIKitDynamicsPeopleHeaderActions?
	private weak var lastContainer: UIView?
	private weak var fadingContainer: UIView?
	/// Page a programmatic slide (rail tap / settle snap) is heading to, so
	/// renders during the slide don't jump-cut it.
	private var programmaticTargetIndex: Int?
	private var lastPagerWidth: CGFloat = 0
	private var environment = UIKitHostEnvironment()
	private(set) var activeFeed: DynamicsFeedCollectionViewController?
	private let sheet = PageNavigationSheet()
	private let trailing = PageTrailingButton()
	private var account: DynamicsPageAccount?
	private weak var model: DynamicsViewModel?
	private var pickerState: DynamicsFollowingPickerState?
	private var showsNavigationCompose = false
	private lazy var composeItem: UIBarButtonItem = {
		let item = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction {
			[weak self] _ in self?.compose()
		})
		item.tintColor = .label
		item.accessibilityLabel = String(localized: "New Moment")
		return item
	}()

	func updateAccount(_ account: DynamicsPageAccount, model: DynamicsViewModel, picker: DynamicsFollowingPickerState) {
		if self.account != account || self.model !== model { sheet.dismiss(animated: false) }
		self.account = account
		self.model = model
		pickerState = picker
		(sheet.root as? DynamicsFollowingPickerController)?.apply(picker)
	}

	func compose() {
		guard let account, account.isCurrent, let model else { return }
		let composer = ComposeMomentController(session: ComposeMomentSession(), onPost: { text, pictures in
			guard account.isCurrent else { return .cancelled }
			let result = await model.postMoment(text: text, pictures: pictures,
												expectedSession: account.generation, expectedIdentityRevision: account.revision)
			if case .posted = result, account.isCurrent {
				Task { if account.isCurrent { await model.refresh() } }
			}
			return result
		}, onClose: { [weak self] in self?.sheet.dismiss() })
		sheet.present(composer, from: self, detents: [.large()]) { composer.stop() }
	}

	func showFollowing(catalog: DynamicsFollowingPeopleCatalog, onSelect: @escaping (Int?) -> Void) {
		guard let account, account.isCurrent, let pickerState else { return }
		let picker = DynamicsFollowingPickerController(style: .insetGrouped)
		picker.apply(pickerState)
		picker.onSelect = { if account.isCurrent { onSelect($0) } }
		picker.onSelectSort = { [weak catalog] order in
			guard account.isCurrent else { return }
			catalog?.sortOrder = order
		}
		picker.onClose = { [weak self] in self?.sheet.dismiss() }
		if sheet.present(picker, from: self, detents: [.medium()], cleanup: { picker.stopLoading() }) {
			picker.load(catalog: catalog)
		}
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		trailing.update(showsNavigationCompose ? composeItem : nil, from: self)
		session?.start()
	}

	private var headerTop: NSLayoutConstraint?
	private lazy var headerLeading = header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor)
	private lazy var headerTrailing = header.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
	private lazy var railHeightConstraint = railHost.heightAnchor.constraint(equalToConstant: 0)
	private lazy var contentTopToHeader = contentArea.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8)
	private lazy var contentTopToRail = contentArea.topAnchor.constraint(equalTo: railHost.bottomAnchor, constant: 8)

	override func viewWillLayoutSubviews() {
		super.viewWillLayoutSubviews()
		let margin = FeedColumnPolicy.feedMargin(for: view.safeAreaLayoutGuide.layoutFrame.width,
												 divided: view.activeVerticalDivision != nil)
		if headerLeading.constant != margin {
			headerLeading.constant = margin
			headerTrailing.constant = -margin
		}
		let offset = max(4, view.phoneHeaderClearance)
		if headerTop?.constant != offset { headerTop?.constant = offset }
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		let width = pager.bounds.width
		if width > 1, abs(width - lastPagerWidth) > 0.5 {
			lastPagerWidth = width
			layoutAuthorPages()
			if pagerMode, !authorSequence.isEmpty, !pagerGestureActive {
				let index = min(max(displayedAuthorIndex, 0), authorSequence.count - 1)
				pager.contentOffset = CGPoint(x: CGFloat(index) * width, y: 0)
			}
		} else if pager.bounds.height > 1 {
			// Rail show/hide and rotation change page height without width.
			layoutAuthorPages()
		}
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground
		view.trackDivisionLayout()
		for child in [header, railHost, contentArea] {
			child.translatesAutoresizingMaskIntoConstraints = false
			view.addSubview(child)
		}
		railHost.isHidden = true
		pager.isPagingEnabled = true
		pager.showsHorizontalScrollIndicator = false
		pager.showsVerticalScrollIndicator = false
		pager.alwaysBounceHorizontal = true
		pager.isDirectionalLockEnabled = true
		pager.contentInsetAdjustmentBehavior = .never
		pager.backgroundColor = .clear
		pager.delegate = self
		pager.isHidden = true
		pager.translatesAutoresizingMaskIntoConstraints = false
		contentArea.addSubview(pager)
		let safe = view.safeAreaLayoutGuide
		let top = header.topAnchor.constraint(equalTo: safe.topAnchor)
		headerTop = top
		NSLayoutConstraint.activate([
			top,
			headerLeading, headerTrailing,
			railHost.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
			railHost.leadingAnchor.constraint(equalTo: header.leadingAnchor),
			railHost.trailingAnchor.constraint(equalTo: header.trailingAnchor),
			railHeightConstraint,
			contentTopToHeader,
			contentArea.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
			contentArea.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
			contentArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			pager.topAnchor.constraint(equalTo: contentArea.topAnchor),
			pager.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
			pager.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
			pager.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),
		])
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: DynamicsPageController, _) in
			if let state = self.lastRailState, !self.railHost.isHidden {
				self.railHeightConstraint.constant = self.railHeight(for: state)
			}
		}
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		var environment = environment
		// Refresh comes from the session via setRefresh; a host update
		// without one must not detach the active feed's refresh control.
		if environment.onRefresh == nil { environment.onRefresh = self.environment.onRefresh }
		self.environment = environment
		if isViewLoaded { syncHostEnvironments() }
	}

	func updatePage(account: DynamicsPageAccount, coordinator: AppCoordinator, environment: CommentFeedEnvironment,
					parentLink: ContentLinkContext?, defersLinks: Bool, reducesMotion: Bool) {
		guard account == .capture() else { return }
		if session?.account != account || session?.coordinator !== coordinator {
			if session != nil { tearDown() }
			session = DynamicsPageSession(page: self, account: account, coordinator: coordinator)
		}
		session?.update(environment, parentLink: parentLink, defersLinks: defersLinks, reducesMotion: reducesMotion)
		if viewIfLoaded?.window != nil { session?.start() }
	}

	func setRefresh(_ refresh: @escaping @MainActor () async -> Bool) { environment.onRefresh = refresh }

	func repost(_ item: DynamicFeedResult.DynamicItem) {
		guard let account, let model else { return }
		sheet.showRepost(item, from: self, account: account) { text in
			await model.repost(item: item, content: text)
		}
	}

	func render(_ state: DynamicsPageHeader, accent: UIColor, reduceTransparency: Bool,
				content pageContent: DynamicsPageContent? = nil) {
		loadViewIfNeeded()
		lastHeader = state
		showsNavigationCompose = account?.loggedIn == true && !state.showsCompose
		trailing.update(showsNavigationCompose ? composeItem : nil, from: self)
		header.configure(state, accent: accent, reduceTransparency: reduceTransparency)
		applyRail(pageContent)
		if let pageContent, let pages = pageContent.authorPages, !pages.isEmpty {
			applyAuthorPages(pageContent, pages: pages)
		} else {
			applySingleFeed(tab: state.activeTab, content: pageContent)
		}
		registerBottomContentScrollView(in: contentArea)
	}

	func didFinishHostUpdate() { activeFeed?.didFinishHostUpdate() }

	func tearDown() {
		session?.stop()
		session = nil
		environment.onRefresh = nil
		sheet.dismiss(animated: false)
		trailing.update(nil, from: self)
		showsNavigationCompose = false
		account = nil
		pickerState = nil
		model = nil
		for feed in feeds.values { removeFeed(feed) }
		feeds.removeAll()
		for feed in authorFeeds.values { removeFeed(feed) }
		authorFeeds.removeAll()
		authorContents.removeAll()
		authorSequence = []
		currentAuthorIndex = 0
		displayedAuthorIndex = 0
		pagerMode = false
		onAuthorPageSettled = nil
		pendingAuthorContent = nil
		interactionStore = nil
		lastRailState = nil
		lastRailActions = nil
		lastContainer = nil
		fadingContainer = nil
		programmaticTargetIndex = nil
		lastPagerWidth = 0
		activeFeed = nil
		if isViewLoaded {
			pager.isHidden = true
			pager.contentSize = .zero
			pager.contentOffset = .zero
			applyRail(nil)
		}
	}

	// MARK: - Fixed people rail

	private func railHeight(for state: DynamicsPeopleHeaderState) -> CGFloat {
		DynamicsFollowingRailMetrics.headerHeight(
			hasViewingBanner: state.viewingPersonName != nil,
			usesAccessibilityLayout: state.usesAccessibilityLayout,
			traitCollection: traitCollection
		)
	}

	private func applyRail(_ content: DynamicsPageContent?) {
		lastRailState = content?.rail
		lastRailActions = content?.railActions
		if let state = content?.rail, let actions = content?.railActions {
			configureRailHost(state: state, actions: actions)
			setRailVisible(true, height: railHeight(for: state))
		} else {
			setRailVisible(false, height: 0)
		}
	}

	private func configureRailHost(state: DynamicsPeopleHeaderState, actions: UIKitDynamicsPeopleHeaderActions) {
		var state = state
		// While paging, the pink ring jumps to the nearest page's avatar as
		// it crosses halfway, ahead of the settled selection.
		if pagerGestureActive, authorSequence.indices.contains(displayedAuthorIndex) {
			let mid = authorSequence[displayedAuthorIndex]
			state.selectedMID = mid
			state.selectedPerson = mid.flatMap { id in state.people.first { $0.mid == id } }
		}
		railHost.configure(state: state, actions: actions)
	}

	private func setRailVisible(_ visible: Bool, height: CGFloat) {
		let toggling = railHost.isHidden == visible
		railHeightConstraint.constant = height
		contentTopToRail.isActive = visible
		contentTopToHeader.isActive = !visible
		if visible { railHost.isHidden = false }
		if toggling, view.window != nil, !UIAccessibility.isReduceMotionEnabled {
			UIView.animate(
				withDuration: 0.16, delay: 0,
				options: [.beginFromCurrentState, .allowUserInteraction]
			) {
				self.view.layoutIfNeeded()
			} completion: { [weak self] _ in
				if !visible { self?.railHost.isHidden = true }
			}
		} else if !visible {
			railHost.isHidden = true
		}
	}

	// MARK: - Author pager

	private var pagerGestureActive: Bool { pager.isDragging || pager.isDecelerating }

	private func applyAuthorPages(_ content: DynamicsPageContent, pages: [DynamicsAuthorPageContent]) {
		let wasPagerMode = pagerMode
		pagerMode = true
		interactionStore = content.interactionStore
		onAuthorPageSettled = content.onAuthorPageSettled
		for page in pages { authorContents[AuthorKey(mid: page.mid)] = page }
		let sequence = pages.map(\.mid)
		let sequenceChanged = sequence != authorSequence
		if sequenceChanged, pagerGestureActive, !Self.isAppendOnly(from: authorSequence, to: sequence) {
			// Never reshuffle pages under the finger; settle applies this.
			pendingAuthorContent = content
			updateMountedAuthorPages()
			syncHostEnvironments()
			transitionContainer(to: pager)
			return
		}
		pendingAuthorContent = nil
		let previousIndex = currentAuthorIndex
		authorSequence = sequence
		currentAuthorIndex = min(max(content.currentAuthorIndex, 0), sequence.count - 1)
		if !pagerGestureActive { displayedAuthorIndex = currentAuthorIndex }
		layoutAuthorPages()
		mountAuthorPages(around: currentAuthorIndex)
		updateMountedAuthorPages()
		if !pagerGestureActive { evictAuthorPages(keepingAround: currentAuthorIndex) }
		activeFeed = authorFeeds[AuthorKey(mid: sequence[currentAuthorIndex])]
		syncHostEnvironments()
		transitionContainer(to: pager)
		if !pagerGestureActive {
			syncPagerOffset(previousIndex: previousIndex, sequenceChanged: sequenceChanged,
							wasPagerMode: wasPagerMode)
		}
	}

	private static func isAppendOnly(from old: [Int?], to new: [Int?]) -> Bool {
		new.count >= old.count && Array(new.prefix(old.count)) == old
	}

	private func syncPagerOffset(previousIndex: Int, sequenceChanged: Bool, wasPagerMode: Bool) {
		let width = pager.bounds.width
		guard width > 1, !authorSequence.isEmpty else { return }
		let target = CGFloat(currentAuthorIndex) * width
		guard abs(pager.contentOffset.x - target) > 0.5 else { return }
		// Already resting/animating nearest the target page (settle snap,
		// end bounce): leave the offset to the scroll view.
		if !sequenceChanged, nearestAuthorIndex() == currentAuthorIndex { return }
		if programmaticTargetIndex == currentAuthorIndex { return }
		// Adjacent author (rail tap) slides like a swipe; far jumps cut.
		let animated = wasPagerMode && !sequenceChanged
			&& abs(currentAuthorIndex - previousIndex) == 1
			&& view.window != nil && !UIAccessibility.isReduceMotionEnabled
		programmaticTargetIndex = animated ? currentAuthorIndex : nil
		pager.setContentOffset(CGPoint(x: target, y: 0), animated: animated)
	}

	private func nearestAuthorIndex() -> Int {
		let width = pager.bounds.width
		guard width > 1, !authorSequence.isEmpty else { return currentAuthorIndex }
		return min(max(Int((pager.contentOffset.x / width).rounded()), 0), authorSequence.count - 1)
	}

	private func layoutAuthorPages() {
		let size = pager.bounds.size
		guard size.width > 1, size.height > 1 else { return }
		let contentSize = CGSize(width: size.width * CGFloat(authorSequence.count), height: size.height)
		if pager.contentSize != contentSize { pager.contentSize = contentSize }
		for (key, feed) in authorFeeds {
			guard let index = authorSequence.firstIndex(of: key.mid) else { continue }
			let frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
			if feed.view.frame != frame { feed.view.frame = frame }
		}
	}

	private func mountAuthorPages(around index: Int) {
		for candidate in (index - 1)...(index + 1) { mountAuthorPage(at: candidate) }
	}

	private func mountAuthorPage(at index: Int) {
		guard authorSequence.indices.contains(index) else { return }
		let key = AuthorKey(mid: authorSequence[index])
		guard authorFeeds[key] == nil, let page = authorContents[key] else { return }
		let feed = DynamicsFeedCollectionViewController()
		addChild(feed)
		let size = pager.bounds.size
		feed.view.frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
		pager.addSubview(feed.view)
		feed.didMove(toParent: self)
		authorFeeds[key] = feed
		// Measure columns at the real page width before applying content,
		// so a neighbor dragged in mid-fling is already laid out.
		feed.view.layoutIfNeeded()
		if let interactionStore {
			feed.update(snapshot: page.snapshot, interactionStore: interactionStore,
						actions: page.actions, onOpenURL: page.onOpenURL)
		}
		syncHostEnvironment(feed)
	}

	private func updateMountedAuthorPages() {
		guard let interactionStore else { return }
		for (key, feed) in authorFeeds {
			guard let page = authorContents[key] else { continue }
			feed.update(snapshot: page.snapshot, interactionStore: interactionStore,
						actions: page.actions, onOpenURL: page.onOpenURL)
		}
	}

	/// Keep the current page and two on either side (scroll positions
	/// survive short back-and-forth swipes); drop the rest.
	private func evictAuthorPages(keepingAround index: Int) {
		for (key, feed) in authorFeeds {
			guard let pageIndex = authorSequence.firstIndex(of: key.mid),
				  abs(pageIndex - index) > 2 else { continue }
			authorFeeds[key] = nil
			removeFeed(feed)
		}
	}

	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		guard scrollView === pager, pagerMode, pager.bounds.width > 1, !authorSequence.isEmpty else { return }
		// Mount pages entering the viewport; a fling can reach past the
		// pre-mounted neighbor.
		let lower = max(0, Int(floor(pager.contentOffset.x / pager.bounds.width)))
		mountAuthorPage(at: lower)
		mountAuthorPage(at: lower + 1)
		let nearest = nearestAuthorIndex()
		guard nearest != displayedAuthorIndex else { return }
		displayedAuthorIndex = nearest
		if let state = lastRailState, let actions = lastRailActions {
			configureRailHost(state: state, actions: actions)
		}
		if pagerGestureActive, PlayerPlaybackPreferences.interactionHapticsEnabled {
			UISelectionFeedbackGenerator().selectionChanged()
		}
	}

	func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
		guard scrollView === pager else { return }
		programmaticTargetIndex = nil
	}

	func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
		guard scrollView === pager, !decelerate else { return }
		settleAuthorPager()
	}

	func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
		guard scrollView === pager else { return }
		settleAuthorPager()
	}

	func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
		guard scrollView === pager else { return }
		settleAuthorPager()
	}

	private func settleAuthorPager() {
		guard pagerMode, pager.bounds.width > 1, !authorSequence.isEmpty else { return }
		programmaticTargetIndex = nil
		let index = nearestAuthorIndex()
		displayedAuthorIndex = index
		let target = CGFloat(index) * pager.bounds.width
		if abs(pager.contentOffset.x - target) > 0.5 {
			let animated = !UIAccessibility.isReduceMotionEnabled
			programmaticTargetIndex = animated ? index : nil
			pager.setContentOffset(CGPoint(x: target, y: 0), animated: animated)
		}
		mountAuthorPages(around: index)
		evictAuthorPages(keepingAround: index)
		if let pending = pendingAuthorContent {
			pendingAuthorContent = nil
			if index == pending.currentAuthorIndex, let pages = pending.authorPages, !pages.isEmpty {
				// Settled back on the rendered author: the deferred
				// sequence change can apply now.
				applyRail(pending)
				applyAuthorPages(pending, pages: pages)
				return
			}
			// Different author: the session render after selection below
			// carries fresh content with the new sequence.
		}
		guard index != currentAuthorIndex else {
			if let state = lastRailState, let actions = lastRailActions {
				configureRailHost(state: state, actions: actions)
			}
			return
		}
		// Landing on a new author selects it, which loads it if the page
		// was only showing cached/placeholder content.
		onAuthorPageSettled?(authorSequence[index])
	}

	// MARK: - Single feed tabs

	private func applySingleFeed(tab: DynamicsPrimaryTab, content: DynamicsPageContent?) {
		pagerMode = false
		pendingAuthorContent = nil
		programmaticTargetIndex = nil
		// A fling still decelerating must not settle (and select) off-tab.
		if pager.isDecelerating { pager.setContentOffset(pager.contentOffset, animated: false) }
		if let content { interactionStore = content.interactionStore }
		let feed = feeds[tab] ?? installFeed(for: tab)
		activeFeed = feed
		if let content, let snapshot = content.singleSnapshot, let actions = content.singleActions,
		   let store = content.interactionStore, let onOpenURL = content.singleOnOpenURL {
			feed.update(snapshot: snapshot, interactionStore: store, actions: actions, onOpenURL: onOpenURL)
		}
		syncHostEnvironments()
		transitionContainer(to: feed.view)
	}

	private func installFeed(for tab: DynamicsPrimaryTab) -> DynamicsFeedCollectionViewController {
		let feed = DynamicsFeedCollectionViewController()
		addChild(feed)
		feed.view.frame = contentArea.bounds
		feed.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		contentArea.addSubview(feed.view)
		feed.didMove(toParent: self)
		feeds[tab] = feed
		return feed
	}

	private func removeFeed(_ feed: DynamicsFeedCollectionViewController) {
		feed.tearDown()
		feed.willMove(toParent: nil)
		feed.view.removeFromSuperview()
		feed.removeFromParent()
	}

	private func transitionContainer(to next: UIView) {
		let previous = lastContainer
		lastContainer = next
		next.isHidden = false
		contentArea.bringSubviewToFront(next)
		guard let previous, previous !== next else {
			if fadingContainer !== next { next.alpha = 1 }
			return
		}
		let animate = view.window != nil && !UIAccessibility.isReduceMotionEnabled
		fadingContainer = animate ? next : nil
		if animate { next.alpha = 0 }
		UIView.animate(
			withDuration: animate ? 0.16 : 0,
			delay: 0,
			options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction],
			animations: {
				previous.alpha = 0
				next.alpha = 1
			},
			completion: { [weak self, weak previous, weak next] _ in
				guard let self else { return }
				if self.fadingContainer === next { self.fadingContainer = nil }
				guard let previous, self.lastContainer !== previous else { return }
				previous.isHidden = true
				previous.alpha = 1
			}
		)
	}

	private func syncHostEnvironments() {
		for feed in feeds.values { syncHostEnvironment(feed) }
		for feed in authorFeeds.values { syncHostEnvironment(feed) }
	}

	private func syncHostEnvironment(_ feed: DynamicsFeedCollectionViewController) {
		let selected = feed === activeFeed
		var host = environment
		host.isActive = selected && environment.isActive
		if !selected { host.onRefresh = nil }
		feed.applyHostEnvironment(host)
		feed.view.isUserInteractionEnabled = selected
		feed.view.accessibilityElementsHidden = !selected
	}
}

@MainActor
private final class DynamicsHeaderView: UIStackView {
	private let tabs = PillBarView<DynamicsPrimaryTab>()
	private let sort = UIButton(type: .system)
	private let group = UIButton(type: .system)
	private let compose = UIButton(type: .system)
	private let material = UIVisualEffectView()
	private var state: DynamicsPageHeader?
	private var lastGroupButtonKey: (tagID: Int?, title: String, loading: Bool, accent: UIColor)?
	private var lastSortButtonKey: (order: DynamicsUpSortOrder, accent: UIColor)?
	private var reducedTransparency: Bool?
	private lazy var tabHeight = tabs.heightAnchor.constraint(equalToConstant: 42)

	override init(frame: CGRect) {
		super.init(frame: frame)
		alignment = .center
		spacing = 12
		addArrangedSubview(tabs)
		addArrangedSubview(sort)
		addArrangedSubview(group)
		addArrangedSubview(compose)
		sort.showsMenuAsPrimaryAction = true
		sort.setContentHuggingPriority(.required, for: .horizontal)
		sort.setContentCompressionResistancePriority(.required, for: .horizontal)
		sort.accessibilityIdentifier = "dynamics.sort"
		sort.accessibilityLabel = String(localized: "Sort Following")
		group.showsMenuAsPrimaryAction = true
		group.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		group.accessibilityIdentifier = "dynamics.group"
		compose.accessibilityIdentifier = "dynamics.compose"
		compose.accessibilityLabel = String(localized: "New Moment")
		compose.tintColor = .label
		compose.setImage(UIImage(systemName: "square.and.pencil"), for: .normal)
		compose.addAction(UIAction { [weak self] _ in self?.state?.onCompose() }, for: .touchUpInside)
		let diameter = AppTopBarCircleButton.visualDiameter
		material.layer.cornerRadius = diameter / 2
		material.clipsToBounds = true
		material.isUserInteractionEnabled = false
		material.translatesAutoresizingMaskIntoConstraints = false
		compose.insertSubview(material, at: 0)
		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: DynamicsHeaderView, _) in
			self.updateMaterialBorder()
		}
		let target = max(44, diameter)
		let composeWidth = compose.widthAnchor.constraint(equalToConstant: target)
		composeWidth.priority = UILayoutPriority(999)
		let groupWidth = group.widthAnchor.constraint(greaterThanOrEqualToConstant: 44)
		groupWidth.priority = UILayoutPriority(999)
		NSLayoutConstraint.activate([
			tabHeight, composeWidth, compose.heightAnchor.constraint(equalToConstant: target),
			sort.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
			sort.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
			material.centerXAnchor.constraint(equalTo: compose.centerXAnchor),
			material.centerYAnchor.constraint(equalTo: compose.centerYAnchor),
			material.widthAnchor.constraint(equalToConstant: diameter),
			material.heightAnchor.constraint(equalToConstant: diameter),
			groupWidth, group.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
			group.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.42),
		])
	}

	@available(*, unavailable)
	required init(coder: NSCoder) { fatalError() }

	private func updateMaterialBorder() {
		let dark = traitCollection.userInterfaceStyle == .dark
		let opacity: CGFloat
		if reducedTransparency == true {
			opacity = dark ? 0.09 : 0.07
		} else if #available(iOS 26, *) {
			material.layer.borderWidth = 0
			return
		} else {
			opacity = dark ? 0.14 : 0.10
		}
		material.layer.borderWidth = AppStroke.hairlineWidth
		material.layer.borderColor = (dark ? UIColor.white : .black).withAlphaComponent(opacity).cgColor
	}

	func configure(_ state: DynamicsPageHeader, accent: UIColor, reduceTransparency: Bool) {
		let previous = self.state
		self.state = state
		tabs.configure(entries: DynamicsPrimaryTab.allCases.map {
			.init(id: $0, title: $0.filter.title)
		}, selection: state.activeTab, style: .sectionTabs, verticalInset: 0) { tab in
			UISelectionFeedbackGenerator().selectionChanged()
			state.onSelectTab(tab)
		}
		tabHeight.constant = tabs.intrinsicBarHeight(for: .sectionTabs, verticalInset: 0)
		compose.isHidden = !state.showsCompose
		compose.setPreferredSymbolConfiguration(
			.init(pointSize: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).pointSize,
				  weight: .semibold), forImageIn: .normal
		)
		if reducedTransparency != reduceTransparency {
			reducedTransparency = reduceTransparency
			material.backgroundColor = reduceTransparency ? .secondarySystemGroupedBackground : .clear
			updateMaterialBorder()
			if reduceTransparency {
				material.effect = nil
			} else if #available(iOS 26, *) {
				let effect = UIGlassEffect(style: .regular)
				effect.isInteractive = true
				material.effect = effect
			} else {
				material.effect = UIBlurEffect(style: .systemUltraThinMaterial)
			}
		}
		sort.isHidden = !state.showsSort
		if !sort.isHidden {
			let needsSortUpdate = lastSortButtonKey == nil
				|| lastSortButtonKey?.order != state.sortOrder
				|| lastSortButtonKey?.accent !== accent
			if needsSortUpdate {
				lastSortButtonKey = (state.sortOrder, accent)
				var config = UIButton.Configuration.plain()
				config.contentInsets = .init(top: 6, leading: 4, bottom: 6, trailing: 4)
				config.baseForegroundColor = state.sortOrder == .updatesFirst ? .secondaryLabel : accent
				config.image = UIImage(
					systemName: "arrow.up.arrow.down",
					withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
				)
				sort.configuration = config
				sort.accessibilityValue = state.sortOrder.title
			}
			if previous == nil || sort.menu == nil || previous?.sortOrder != state.sortOrder {
				sort.menu = UIMenu(
					title: String(localized: "Sort Following"),
					children: DynamicsUpSortOrder.allCases.map { order in
						UIAction(
							title: order.title,
							image: UIImage(systemName: order.symbolName),
							state: order == state.sortOrder ? .on : .off
						) { [weak self] _ in
							guard let current = self?.state, current.sortOrder != order else { return }
							UISelectionFeedbackGenerator().selectionChanged()
							current.onSelectSort(order)
						}
					}
				)
			}
		} else {
			sort.menu = nil
		}
		group.isHidden = !state.tags.contains { $0.tagid != 0 }
		guard !group.isHidden else { group.menu = nil; return }
		let selected = state.selectedTag
		let title = Self.title(for: selected)
		let needsButtonUpdate = lastGroupButtonKey == nil
			|| lastGroupButtonKey?.tagID != selected?.tagid
			|| lastGroupButtonKey?.title != title
			|| lastGroupButtonKey?.loading != state.loading
			|| lastGroupButtonKey?.accent !== accent
		if needsButtonUpdate {
			lastGroupButtonKey = (selected?.tagid, title, state.loading, accent)
			var config = UIButton.Configuration.plain()
			config.contentInsets = .init(top: 6, leading: 2, bottom: 6, trailing: 2)
			config.baseForegroundColor = selected == nil ? .secondaryLabel : accent
			if selected?.tagid == DynamicsFollowGroupFilterPolicy.specialFollowTagID {
				let star = NSTextAttachment()
				star.image = UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2))
				let label = NSMutableAttributedString(attachment: star)
				label.append(NSAttributedString(string: " " + title))
				config.attributedTitle = AttributedString(label)
			} else {
				config.title = title
			}
			config.titleLineBreakMode = .byTruncatingTail
			config.titleTextAttributesTransformer = .init { incoming in
				var attributes = incoming
				attributes.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize,
											  weight: selected == nil ? .regular : .semibold)
				return attributes
			}
			config.imagePadding = 4
			config.imagePlacement = .trailing
			config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold))
			config.showsActivityIndicator = state.loading
			group.configuration = config
			group.accessibilityLabel = title
		}
		if let previous, group.menu != nil, previous.selectedTag?.tagid == selected?.tagid,
		   previous.tags.elementsEqual(state.tags, by: { $0.tagid == $1.tagid && $0.name == $1.name }) {
			return
		}
		group.menu = UIMenu(children: ([nil] + state.tags.map(Optional.some)).map { tag in
			let checked = tag?.tagid == selected?.tagid
			let special = tag?.tagid == DynamicsFollowGroupFilterPolicy.specialFollowTagID
			return UIAction(title: Self.title(for: tag), image: special ? UIImage(systemName: "star.fill") : nil,
							state: checked ? .on : .off) { [weak self] _ in
				guard let current = self?.state, current.selectedTag?.tagid != tag?.tagid else { return }
				UISelectionFeedbackGenerator().selectionChanged()
				current.onSelectGroup(tag)
			}
		})
	}

	private static func title(for tag: RelationTag?) -> String {
		if tag?.tagid == DynamicsFollowGroupFilterPolicy.specialFollowTagID { return String(localized: "Special Follow") }
		return tag?.name ?? String(localized: "All Following")
	}
}
