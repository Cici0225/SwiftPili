import Observation
import UIKit

extension UserSpaceCollectionsController {
	func observeCollections(from model: UserSpaceViewModel) {
		// tearDown clears the refresh handler, including before queued updates run.
		guard onRefresh != nil else { return }
		let snapshot = withObservationTracking {
			(model.userInfo?.name ?? "", model.userCollections, model.isLoadingCollections)
		} onChange: { [weak self, weak model] in
			DispatchQueue.main.async {
				guard let self, let model else { return }
				self.observeCollections(from: model)
			}
		}
		update(ownerName: snapshot.0, collections: snapshot.1, isLoading: snapshot.2)
	}
}

@MainActor
struct UserSpacePage {
	enum Content {
		case failure
		case feed(UserSpaceFeedTrigger)

		var isFeed: Bool {
			if case .feed = self { return true }
			return false
		}
	}

	let identity: UserSpaceViewModel.LoadIdentity
	let viewModel: UserSpaceViewModel
	let relation: UserSpaceRelationModel
	let relationIdentity: UserSpaceRelationModel.LoadIdentity

	init(identity: UserSpaceViewModel.LoadIdentity, viewModel: UserSpaceViewModel, relation: UserSpaceRelationModel) {
		self.identity = identity
		self.viewModel = viewModel
		self.relation = relation
		// Capture inside route observation so blocklist changes trigger updates.
		relationIdentity = .capture(mid: identity.mid)
	}

	var mid: Int { identity.mid }
	var isCurrent: Bool { identity == .capture(mid: mid) }
	var isOwnProfile: Bool { AuthManager.shared.dedeUserID.flatMap(Int.init) == mid }
	var showsRelationControls: Bool { identity.isLoggedIn && !relation.isLoading && !isOwnProfile }
	var isLocallyBlocked: Bool { LocalContentFilterStore.shared.isUPBlockedLocally(mid) }

	var content: Content {
		guard !viewModel.headerLoadFailed else { return .failure }
		return .feed(UserSpaceFeedTrigger(
			identity: identity, viewModel: viewModel, profile: profileState,
			coverPresentation: CoverPresentationStore.shared.presentation
		))
	}

	func setBlocked(_ blocked: Bool) {
		guard isCurrent, identity.isLoggedIn, !isOwnProfile, relation.isBlocked != blocked,
			  !BlocklistManager.shared.isMutating(mid: mid) else { return }
		relation.setBlocked(blocked, mid: mid)
	}

	func selectDynamicFilter(_ filter: UserSpaceDynamicFilter) {
		guard isCurrent else { return }
		viewModel.dynamicFilter = filter
		guard filter != .all, viewModel.filteredDynamics.count < 3,
			  viewModel.dynamicsHasMore, !viewModel.isLoadingDynamics else { return }
		Task {
			guard isCurrent, viewModel.dynamicFilter == filter else { return }
			await viewModel.loadMoreDynamics(mid: mid)
		}
	}

	func loadActiveTabIfNeeded() async {
		await loadTabIfNeeded(viewModel.selectedTab)
	}

	func loadTabIfNeeded(_ tab: UserSpaceTab) async {
		guard !Task.isCancelled, isCurrent else { return }
		switch tab {
		case .dynamic: await viewModel.loadDynamicsIfNeeded(mid: mid)
		case .video where viewModel.showsArticles: await viewModel.loadArticlesIfNeeded(mid: mid)
		case .video: await viewModel.loadVideosIfNeeded(mid: mid)
		case .favorite: await viewModel.loadFavoritesIfNeeded(mid: mid)
		case .coins, .likes, .bangumi: await viewModel.loadPrivacyGatedTabIfNeeded(tab, mid: mid)
		case .home: break
		}
	}
}

@MainActor
final class UserSpacePageController: UIViewController, UIKitCollectionControllable, FullScreenSwipeBackExcluding {
	private struct TabLoadKey: Equatable {
		let tab: UserSpaceTab
		let showsArticles: Bool
	}

	private var environment = UIKitHostEnvironment()
	private var routeRevision = 0
	private var renderRoute: (() -> Void)?

	func observeRoute(_ state: UserSpaceRouteState,
					  render: @escaping (UserSpacePageController, UserSpacePage, UserSpacePage.Content, Bool) -> Void) {
		renderRoute = { [weak self] in
			guard let self else { return }
			self.routeRevision += 1
			let revision = self.routeRevision
			let (page, content, ownProfile) = withObservationTracking {
				let page = state.page
				return (page, page.content, page.isOwnProfile)
			} onChange: { [weak self] in
				DispatchQueue.main.async {
					guard let self, self.routeRevision == revision else { return }
					self.renderRoute?()
					self.didFinishHostUpdate()
				}
			}
			if !content.isFeed { state.showsInlineTitle = false }
			render(self, page, content, ownProfile)
		}
		renderRoute?()
	}

	private var page: UserSpacePage?
	private var isPageVisible = false
	private(set) var spaceTask: Task<Void, Never>?
	private(set) var relationTask: Task<Void, Never>?
	private var feed: UserSpaceFeedCollectionViewController?
	private var failure: UIScrollView?
	private var tabKey: TabLoadKey?
	private var tabTask: Task<Void, Never>?
	private var retryTask: Task<Void, Never>?
	private let sheet = PageNavigationSheet()
	private let preview = DynamicsPreview()
	private var comments: DynamicsCommentPresentation?
	private(set) var interactions: MomentInteractionStore?
	private let trailing = PageTrailingButton()
	private let menuButton = UserSpacePageMenuButton(type: .custom)
	private lazy var menuItem: UIBarButtonItem = {
		menuButton.frame.size = CGSize(width: 44, height: 44)
		return UIBarButtonItem(customView: menuButton)
	}()
	private var onSelectVideo: ((VideoRouteTarget) -> Void)?
	private let swipeSwitcher = HorizontalSwipeSwitcher()
	private var previewFeed: UserSpaceFeedCollectionViewController?
	private var previewTab: UserSpaceTab?
	private var lastTrigger: UserSpaceFeedTrigger?
	private var lastActions: UserSpaceFeedActions?
	private var swipeGeneration = 0
	/// Frozen profile-header snapshot pinned above the sliding content
	/// while swipe paging; nil when not dragging.
	private var swipeHeaderOverlay: UIView?
	private var swipeBoundaryY: CGFloat = 0

	/// iOS 26's system full-screen content pop, disabled while this page
	/// is on top so it cannot steal the horizontal tab swipe; the
	/// leading-edge pop stays. Restored on disappear.
	private var contentPopWasEnabled: Bool?

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		if #available(iOS 26.0, *), let contentPop = navigationController?.interactiveContentPopGestureRecognizer {
			if contentPopWasEnabled == nil { contentPopWasEnabled = contentPop.isEnabled }
			contentPop.isEnabled = false
		}
		isPageVisible = true
		startPageLoads()
		trailing.update(feed == nil ? nil : menuItem, from: self)
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		// Restore here, not viewDidDisappear: after a pop completes the
		// navigation controller is already detached.
		if #available(iOS 26.0, *), let contentPopWasEnabled,
		   let contentPop = navigationController?.interactiveContentPopGestureRecognizer {
			contentPop.isEnabled = contentPopWasEnabled
		}
		contentPopWasEnabled = nil
	}

	override func viewDidDisappear(_ animated: Bool) {
		super.viewDidDisappear(animated)
		stopPageLoads()
	}

	private func startPageLoads() {
		guard isPageVisible, let page else { return }
		// Keep completed handles until the corresponding identity or appearance changes.
		if spaceTask == nil {
			spaceTask = Task {
				guard !Task.isCancelled, page.isCurrent else { return }
				await page.viewModel.loadIfNeeded(identity: page.identity)
			}
		}
		if relationTask == nil {
			relationTask = Task {
				guard !Task.isCancelled, page.relationIdentity == .capture(mid: page.mid) else { return }
				await page.relation.load(mid: page.mid)
			}
		}
	}

	private func stopPageLoads() {
		isPageVisible = false
		spaceTask?.cancel()
		spaceTask = nil
		relationTask?.cancel()
		relationTask = nil
	}

	func showCollections() {
		guard let page, page.isCurrent, feed != nil else { return }
		let root = UserSpaceCollectionsController(style: .plain)
		root.onClose = { [weak self] in self?.sheet.dismiss() }
		root.onRefresh = {
			guard page.isCurrent else { return }
			await page.viewModel.loadCollectionsIfNeeded(mid: page.mid, force: true)
		}
		root.onOpenVideo = { [weak self] target in
			self?.sheet.dismiss { [weak self] in
				guard let self, self.page?.identity == page.identity, self.page?.viewModel === page.viewModel,
					  page.isCurrent, viewIfLoaded?.window != nil else { return }
				onSelectVideo?(target)
			}
		}
		root.observeCollections(from: page.viewModel)
		guard sheet.present(root, from: self, form: false, detents: [.medium(), .large()], cleanup: { root.tearDown() }) else { return }
		root.loadInitial(page: page)
	}

	private func editProfile() {
		guard let page, page.isCurrent, page.isOwnProfile, sheet.root == nil,
			  let user = page.viewModel.userInfo, user.mid == page.mid,
			  viewIfLoaded?.window != nil, presentedViewController == nil else { return }
		let model = MineViewModel()
		model.userInfo = user
		let editor = MineProfileEditorController(user: user, model: model)
		editor.onDone = { [weak self, weak editor] in
			guard let self, let editor, sheet.root === editor else { return }
			sheet.dismiss { [weak self] in self?.refreshProfileHeader() }
		}
		guard sheet.present(editor, from: self, form: false, detents: [.large()], cleanup: { [weak self] in
			editor.tearDown()
			self?.refreshProfileHeader()
		}) else { editor.tearDown(); return }
		editor.navigationController?.sheetPresentationController?.prefersGrabberVisible = false
		editor.update(user: user)
	}

	private func refreshProfileHeader() {
		guard let page, page.isCurrent, page.isOwnProfile else { return }
		Task { await page.viewModel.retryHeader(mid: page.mid) }
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .systemBackground
		swipeSwitcher.onDragChanged = { [weak self] translation in
			self?.applySwipeDrag(translation)
		}
		swipeSwitcher.onDragEnded = { [weak self] translation, velocity in
			self?.finishSwipeDrag(translation: translation, velocity: velocity)
		}
		swipeSwitcher.install(on: view)
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		self.environment = environment
		feed?.applyHostEnvironment(environment)
		previewFeed?.applyHostEnvironment(environment)
		failure?.contentInset.bottom = environment.bottomSafeAreaInset
	}

	func didFinishHostUpdate() {
		feed?.didFinishHostUpdate()
		previewFeed?.didFinishHostUpdate()
	}

	func updatePage(_ page: UserSpacePage, content: UserSpacePage.Content, ownProfile: Bool,
					comments context: CommentFeedEnvironment, parentLink: ContentLinkContext?,
					defersLinks: Bool, reducesMotion: Bool, onTitle: @escaping (Bool) -> Void) {
		let samePage = self.page?.identity == page.identity && self.page?.viewModel === page.viewModel
		let store = (samePage ? interactions : nil) ?? MomentInteractionStore(logTag: "UserSpace")
		let current = { [weak self] in self?.interactions === store && page.isCurrent }
		let actions = UserSpaceFeedActions(
			onInlineTitleChange: onTitle,
			onSelectVideo: { if current() { _ = context.coordinator?.navigateToVideo($0) } },
			onNavigate: { if current() { context.coordinator?.navigate(to: $0) } },
			onOpenURL: { url in
				guard current() else { return }
				guard BiliURLParser.handlesContent(url) else { context.openURL?(url); return }
				_ = context.coordinator?.openContentURL(url, context: parentLink)
			},
			onPreviewImages: { [weak self] item in
				guard let self, current() else { return }
				preview.show(item, from: self)
			},
			onCommentDynamic: { [weak self] item in
				guard let self, current() else { return }
				if let id = item.idStr, !id.isEmpty {
					MomentDetailSeedCache.seed(item, likeState: store.likeState(for: item))
					context.coordinator?.navigate(to: .momentDetail(id))
					return
				}
				guard comments == nil else { return }
				let fallback = DynamicsCommentPresentation(item)
				if fallback.present(from: self, environment: context, parentLink: parentLink,
									reducesMotion: reducesMotion, defersLinks: defersLinks,
									onClose: { [weak self, weak fallback] in
										if self?.comments === fallback { self?.comments = nil }
									}) {
					comments = fallback
				}
			},
			onRepostDynamic: { [weak self] item in
				guard let self, current() else { return }
				sheet.showRepost(item, from: self, account: .capture()) { text in
					guard current() else { return false }
					return await store.repost(item: item, content: text)
				}
			},
			onSelectDynamicFilter: page.selectDynamicFilter,
			isOwnProfile: ownProfile, interactionStore: store,
			onToggleFollow: { if current() { page.relation.toggleFollow(mid: page.mid) } },
			onUnblock: { page.setBlocked(false) },
			onUnblockLocally: { page.toggleLocalBlock(blocked: false) },
			onOpenCollections: { [weak self] in if current() { self?.showCollections() } }
		)
		update(page: page, content: content, actions: actions)
		comments?.update(context, parentLink: parentLink, reducesMotion: reducesMotion, defersLinks: defersLinks)
	}

	private func clearPresentations() {
		interactions = nil
		preview.dismiss()
		comments?.close(animated: false)
		comments = nil
		sheet.dismiss(animated: false)
	}

	func update(page: UserSpacePage, content: UserSpacePage.Content, actions: UserSpaceFeedActions) {
		if self.page?.relationIdentity != page.relationIdentity || self.page?.relation !== page.relation {
			relationTask?.cancel()
			relationTask = nil
		}
		if self.page?.identity != page.identity || self.page?.viewModel !== page.viewModel {
			spaceTask?.cancel()
			spaceTask = nil
			removePreview()
			clearPresentations()
			cancelRetry()
			cancelTabLoad()
			if self.page?.mid != page.mid || self.page?.viewModel !== page.viewModel { removeFeed() }
		}
		self.page = page
		interactions = actions.interactionStore
		startPageLoads()
		switch content {
		case .failure:
			lastTrigger = nil
			lastActions = nil
			removePreview()
			sheet.dismiss(animated: false)
			trailing.update(nil, from: self)
			onSelectVideo = nil
			removeFeed()
			if failure == nil { installFailure() }
		case .feed(let trigger):
			lastTrigger = trigger
			lastActions = actions
			onSelectVideo = actions.onSelectVideo
			menuButton.configure(page: page, state: .init(trigger: trigger, isOwnProfile: actions.isOwnProfile),
							 onEditProfile: { [weak self] in self?.editProfile() })
			trailing.update(menuItem, from: self)
			failure?.removeFromSuperview()
			failure = nil
			if let feed {
				feed.update(mid: page.mid, viewModel: page.viewModel, trigger: trigger, actions: actions)
			} else {
				let child = UserSpaceFeedCollectionViewController(mid: page.mid, viewModel: page.viewModel)
				feed = child
				addChild(child)
				child.applyHostEnvironment(environment)
				child.update(mid: page.mid, viewModel: page.viewModel, trigger: trigger, actions: actions)
				install(child.view)
				child.didMove(toParent: self)
			}
			if let previewFeed, let previewTab, previewTab != trigger.selectedTab {
				previewFeed.update(mid: page.mid, viewModel: page.viewModel, trigger: trigger, actions: actions)
			}
			let key = TabLoadKey(tab: trigger.selectedTab, showsArticles: trigger.showsArticles)
			guard tabKey != key else { return }
			tabKey = key
			tabTask?.cancel()
			tabTask = Task { await page.loadActiveTabIfNeeded() }
		}
	}

	private func install(_ content: UIView) {
		content.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(content)
		NSLayoutConstraint.activate([
			content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			content.topAnchor.constraint(equalTo: view.topAnchor),
			content.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])
	}

	private func installFailure() {
		let scroll = UIScrollView()
		scroll.alwaysBounceVertical = true
		scroll.contentInset.bottom = environment.bottomSafeAreaInset
		failure = scroll
		install(scroll)
		var config = UIContentUnavailableConfiguration.empty()
		config.background = .clear()
		config.image = UIImage(systemName: "exclamationmark.triangle")
		config.text = String(localized: "Load Failed")
		config.button = .filled()
		config.button.title = String(localized: "Retry")
		config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.retryHeader() }
		let feedback = UIContentUnavailableView(configuration: config)
		feedback.tintColor = .biliAccent
		feedback.translatesAutoresizingMaskIntoConstraints = false
		scroll.addSubview(feedback)
		let guide = scroll.contentLayoutGuide
		NSLayoutConstraint.activate([
			feedback.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
			feedback.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
			feedback.topAnchor.constraint(equalTo: guide.topAnchor),
			feedback.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
			feedback.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
			feedback.heightAnchor.constraint(greaterThanOrEqualToConstant: 320)
		])
	}

	private func retryHeader() {
		guard let page, failure != nil, retryTask == nil, page.isCurrent else { return }
		// refresh clears the failure before its parallel requests finish.
		retryTask = Task { [weak self] in
			defer { if !Task.isCancelled { self?.retryTask = nil } }
			guard !Task.isCancelled, page.isCurrent else { return }
			await page.viewModel.retryHeader(mid: page.mid)
		}
	}

	private func removeFeed() {
		clearSwipeOverlay()
		removePreview()
		cancelTabLoad()
		guard let feed else { return }
		feed.willMove(toParent: nil)
		feed.view.endEditing(true)
		feed.tearDown()
		feed.view.removeFromSuperview()
		feed.removeFromParent()
		self.feed = nil
	}

	// MARK: - Follow-finger tab paging

	private func swipeNeighbor(direction: Int) -> UserSpaceTab? {
		guard let page else { return nil }
		let tabs = page.viewModel.visibleTabs
		guard let index = tabs.firstIndex(of: page.viewModel.selectedTab) else { return nil }
		let next = index + direction
		return tabs.indices.contains(next) ? tabs[next] : nil
	}

	private func ensurePreview(for tab: UserSpaceTab) {
		guard previewTab != tab else { return }
		removePreview()
		guard let page, let feed, let lastTrigger, let lastActions else { return }
		let child = UserSpaceFeedCollectionViewController(mid: page.mid, viewModel: page.viewModel)
		child.forcedTab = tab
		previewFeed = child
		previewTab = tab
		addChild(child)
		child.applyHostEnvironment(environment)
		child.update(mid: page.mid, viewModel: page.viewModel, trigger: lastTrigger, actions: lastActions)
		child.view.backgroundColor = .systemBackground
		child.view.isUserInteractionEnabled = false
		install(child.view)
		// Neighbour preview shows tab content only, never its own header.
		applyContentMask(to: child.view)
		child.didMove(toParent: self)
		child.view.layoutIfNeeded()
		// Align the shared profile header with the current page.
		let collection = child.collectionView
		let maxY = max(child.restingTopContentOffsetY,
					   collection.contentSize.height - collection.bounds.height
						+ collection.adjustedContentInset.bottom)
		collection.contentOffset = CGPoint(
			x: feed.collectionView.contentOffset.x,
			y: min(max(feed.collectionView.contentOffset.y, child.restingTopContentOffsetY), maxY))
		Task { await page.loadTabIfNeeded(tab) }
	}

	private func removePreview() {
		guard let previewFeed else { previewTab = nil; return }
		previewFeed.willMove(toParent: nil)
		previewFeed.tearDown()
		previewFeed.view.removeFromSuperview()
		previewFeed.removeFromParent()
		self.previewFeed = nil
		previewTab = nil
	}

	/// Pin the profile header + tab row in place for the drag: a frozen
	/// snapshot of that region sits on top while the current and neighbour
	/// pages are masked to the content area below the tab row, so only
	/// tab content slides.
	private func beginSwipeOverlayIfNeeded() {
		guard swipeHeaderOverlay == nil, let feed else { return }
		feed.view.layoutIfNeeded()
		swipeBoundaryY = feed.profileHeaderBottomY()
		// Render before masking, or the header would be masked out.
		// An opaque layer render, not snapshotView: the snapshot view
		// came back dimmed and greyed the whole page while dragging.
		let snapshot: UIImageView? = swipeBoundaryY > 0 ? {
			let format = UIGraphicsImageRendererFormat()
			format.opaque = true
			format.scale = view.window?.windowScene?.screen.scale ?? UIScreen.main.scale
			let image = UIGraphicsImageRenderer(bounds: feed.view.bounds, format: format).image { context in
				feed.view.layer.render(in: context.cgContext)
			}
			let imageView = UIImageView(image: image)
			imageView.alpha = 1
			return imageView
		}() : nil
		applyContentMask(to: feed.view)
		let overlay = UIView(frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: swipeBoundaryY))
		overlay.backgroundColor = .systemBackground
		overlay.clipsToBounds = true
		overlay.isUserInteractionEnabled = false
		if let snapshot {
			snapshot.frame = CGRect(origin: .zero, size: feed.view.bounds.size)
			overlay.addSubview(snapshot)
		}
		view.addSubview(overlay)
		swipeHeaderOverlay = overlay
	}

	private func applyContentMask(to contentView: UIView) {
		let size = contentView.bounds.size
		let mask = CAShapeLayer()
		mask.path = UIBezierPath(rect: CGRect(
			x: 0, y: swipeBoundaryY,
			width: max(size.width, view.bounds.width),
			height: max(size.height - swipeBoundaryY, 0))).cgPath
		contentView.layer.mask = mask
	}

	private func clearSwipeOverlay() {
		swipeHeaderOverlay?.removeFromSuperview()
		swipeHeaderOverlay = nil
		feed?.view.layer.mask = nil
		previewFeed?.view.layer.mask = nil
	}

	private func applySwipeDrag(_ translation: CGFloat) {
		guard let feed, failure == nil else { return }
		if swipeHeaderOverlay == nil { swipeGeneration += 1 }
		beginSwipeOverlayIfNeeded()
		let width = max(view.bounds.width, 1)
		let direction = translation < 0 ? 1 : -1
		let neighbor = swipeNeighbor(direction: direction)
		// Rubber-band at the first/last tab, follow the finger otherwise.
		let offset = neighbor != nil ? max(-width, min(width, translation)) : translation * 0.35
		if let neighbor {
			ensurePreview(for: neighbor)
		} else {
			removePreview()
		}
		feed.view.transform = CGAffineTransform(translationX: offset, y: 0)
		previewFeed?.view.transform = CGAffineTransform(
			translationX: CGFloat(direction) * width + offset, y: 0)
		if let swipeHeaderOverlay { view.bringSubviewToFront(swipeHeaderOverlay) }
	}

	private func finishSwipeDrag(translation: CGFloat, velocity: CGFloat) {
		guard let feed, let page else { clearSwipeOverlay(); removePreview(); return }
		beginSwipeOverlayIfNeeded()
		let width = max(view.bounds.width, 1)
		// Native paging decision: project where the flick would land
		// (scroll-view style deceleration) and commit past half a page.
		// A small fast flick no longer zips to the next tab.
		let projected = translation + velocity * 0.18
		let direction = projected < 0 ? 1 : -1
		let target = abs(projected) > width * 0.5 ? swipeNeighbor(direction: direction) : nil
		if let target { ensurePreview(for: target) }
		if let swipeHeaderOverlay { view.bringSubviewToFront(swipeHeaderOverlay) }
		let endOffset = target != nil ? -CGFloat(direction) * width : 0
		let remaining = abs(endOffset - feed.view.transform.tx)
		// Duration follows the remaining distance at the release speed
		// (floored so a slow release still settles), critically damped
		// like UIScrollView paging: no bounce, no fixed 0.28s zip.
		let duration = UIAccessibility.isReduceMotionEnabled ? 0
			: min(0.5, max(0.22, remaining / max(abs(velocity), 650)))
		let springVelocity = remaining > 1 && (endOffset - feed.view.transform.tx) * velocity > 0
			? min(abs(velocity) / remaining, 3) : 0
		let generation = swipeGeneration
		UIView.animate(
			withDuration: duration, delay: 0,
			usingSpringWithDamping: 1, initialSpringVelocity: springVelocity,
			options: [.beginFromCurrentState, .allowUserInteraction]
		) {
			feed.view.transform = CGAffineTransform(translationX: endOffset, y: 0)
			self.previewFeed?.view.transform = CGAffineTransform(
				translationX: CGFloat(direction) * width + endOffset, y: 0)
		} completion: { [weak self] _ in
			guard let self, swipeGeneration == generation else { return }
			feed.view.transform = .identity
			guard let target else { clearSwipeOverlay(); removePreview(); return }
			// Preview now covers the page; switch the tab (underline and
			// content follow via observation), then drop the preview once
			// the real page has rendered underneath it.
			previewFeed?.view.transform = .identity
			page.viewModel.selectedTab = target
			DispatchQueue.main.async { [weak self] in
				guard let self, swipeGeneration == generation else { return }
				clearSwipeOverlay()
				removePreview()
			}
		}
	}

	private func cancelRetry() {
		retryTask?.cancel()
		retryTask = nil
	}

	private func cancelTabLoad() {
		tabTask?.cancel()
		tabTask = nil
		tabKey = nil
	}

	func tearDown() {
		routeRevision += 1
		renderRoute = nil
		stopPageLoads()
		clearPresentations()
		trailing.update(nil, from: self)
		onSelectVideo = nil
		cancelRetry()
		removeFeed()
		failure?.removeFromSuperview()
		failure = nil
		page = nil
		environment = UIKitHostEnvironment()
	}
}
