import SwiftUI
import UIKit

@MainActor
struct UIKitHostEnvironment {
	var isActive: Bool = true
	var isTabSelected: Bool = true
	var scrollToTopTick: Int = 0
	var refreshTick: Int = 0
	var bottomSafeAreaInset: CGFloat = 0
	var keyboardDismissMode: UIScrollView.KeyboardDismissMode = .onDrag
	var onRefresh: (@MainActor () async -> Bool)?
}

@MainActor
protocol UIKitCollectionControllable: UIViewController {
	func applyHostEnvironment(_ environment: UIKitHostEnvironment)
	func didFinishHostUpdate()
	func tearDown()
}

extension UIKitCollectionControllable {
	func didFinishHostUpdate() {}
}

enum CollectionBottomInset {
	static func additional(required: CGFloat, safeArea: CGFloat, applied: CGFloat) -> CGFloat {
		guard required.isFinite, safeArea.isFinite, applied.isFinite else { return 0 }
		let natural = max(0, safeArea - applied)
		return max(0, required - natural)
	}
}

@MainActor
class UIKitBaseCollectionViewController: UIViewController,
	UIKitCollectionControllable,
	UICollectionViewDelegate {
	lazy var collectionView: UICollectionView = {
		let view = UICollectionView(frame: .zero, collectionViewLayout: makeCollectionLayout())
		view.backgroundColor = .clear
		view.alwaysBounceVertical = true
		view.delaysContentTouches = true
		view.canCancelContentTouches = true
		view.keyboardDismissMode = .onDrag
		view.delegate = self
		return view
	}()

	let refreshControl = UIRefreshControl()
	let prefetchCoordinator = UIKitPrefetchCoordinator()

	private(set) var currentContentWidth: CGFloat = FeedWidth.seed
	private var hasMeasuredColumn = false
	private(set) var divisionSpan: CGRect?
	private var hasVerticalDivision: Bool { divisionSpan != nil }

	func adaptiveColumns(_ surface: FeedColumnPolicy.Surface, width: CGFloat) -> Int {
		FeedColumnPolicy.homeColumns(surface, width: width, divided: hasVerticalDivision,
									 accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
	}

	func adaptivePosters(width: CGFloat) -> Int {
		FeedColumnPolicy.posterColumns(width: width, divided: hasVerticalDivision,
									   accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
	}
	var lastReconfiguredWidth: CGFloat = 0

	private(set) var isHostActive = true
	private(set) var isHostTabSelected = true
	private var externalBottomSafeAreaInset: CGFloat = 0
	private var pendingScrollsToTop: Bool?
	private var pendingKeyboardDismissMode: UIScrollView.KeyboardDismissMode?
	private var lastHandledScrollToTopTick = 0
	private var lastHandledRefreshTick = 0
	private var hasAppliedInitialHostState = false

	private var onRefreshHandler: (@MainActor () async -> Bool)?
	private var activeRefreshToken: UUID?
	private var refreshTask: Task<Void, Never>?
	private var pendingScrollToTopAfterRefresh = false
	private var refreshCollapsePending = false
	private var pendingBottomSafeAreaSync = false
	private var refreshScrollGeneration: UInt64 = 0
	private var refreshScrollTask: Task<Void, Never>?
	private var lastPaginationKey: AnyHashable?

	var layoutHorizontalInset: CGFloat { UIKitFeedLayoutMetrics.horizontalInset }

	var adaptiveFeedInset: CGFloat {
		guard let view = viewIfLoaded else { return AppSpacing.inset }
		return FeedColumnPolicy.feedMargin(for: view.safeAreaLayoutGuide.layoutFrame.width,
										   divided: view.activeVerticalDivision != nil)
	}
	var allowsSelectionHighlight: Bool { true }

	override func viewDidLoad() {
		super.viewDidLoad()
		edgesForExtendedLayout = .all
		extendedLayoutIncludesOpaqueBars = true
		view.backgroundColor = .clear

		collectionView.translatesAutoresizingMaskIntoConstraints = false
		if let pendingScrollsToTop { collectionView.scrollsToTop = pendingScrollsToTop }
		if let pendingKeyboardDismissMode { collectionView.keyboardDismissMode = pendingKeyboardDismissMode }
		view.addSubview(collectionView)
		NSLayoutConstraint.activate([
			collectionView.topAnchor.constraint(equalTo: view.topAnchor),
			collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
		])

		refreshControl.addTarget(self, action: #selector(handleRefreshControl), for: .valueChanged)
		syncRefreshControlAttachment()
		registerTraitObservers()
		view.trackDivisionLayout()
	}

	override func viewSafeAreaInsetsDidChange() {
		super.viewSafeAreaInsetsDidChange()
		syncBottomSafeAreaIfNeeded()
	}

	override func viewWillLayoutSubviews() {
		super.viewWillLayoutSubviews()
		// The container already knows its safe width before the first cell is requested.
		// A guessed window width is especially misleading in split panes.
		guard !hasMeasuredColumn else { return }
		let width = view.safeAreaLayoutGuide.layoutFrame.width
		guard width > 1 else { return }
		updateMeasuredWidth(width - layoutHorizontalInset * 2)
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		syncBottomSafeAreaIfNeeded()
		let insetWidth = collectionView.bounds.width
			- collectionView.safeAreaInsets.left
			- collectionView.safeAreaInsets.right
		// Normalize to content coordinates. Scrolling vertically must not trigger a relayout.
		let span = collectionView.activeVerticalDivision.map {
			CGRect(x: $0.minX - collectionView.bounds.minX - collectionView.safeAreaInsets.left,
				   y: 0, width: $0.width, height: collectionView.bounds.height)
		}
		if span != divisionSpan {
			divisionSpan = span
			prefetchCoordinator.cancelAll()
			collectionView.collectionViewLayout.invalidateLayout()
			traitsDidChange()
		}
		let measured = max(0, insetWidth - layoutHorizontalInset * 2)
		if measured > 1 { hasMeasuredColumn = true }
		updateMeasuredWidth(measured)
	}

	private func updateMeasuredWidth(_ measured: CGFloat) {
		guard measured > 1, abs(measured - currentContentWidth) > 0.5 else { return }

		let oldWidth = currentContentWidth
		currentContentWidth = measured
		contentWidthDidChange(from: oldWidth, to: measured)
	}

	func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
		isHostActive = environment.isActive
		isHostTabSelected = environment.isTabSelected
		prefetchCoordinator.isActive = isHostActive && isHostTabSelected
		let targetScrollsToTop = environment.isActive && environment.isTabSelected
		pendingScrollsToTop = targetScrollsToTop
		pendingKeyboardDismissMode = environment.keyboardDismissMode
		if isViewLoaded {
			if collectionView.scrollsToTop != targetScrollsToTop {
				collectionView.scrollsToTop = targetScrollsToTop
			}
			if collectionView.keyboardDismissMode != environment.keyboardDismissMode {
				collectionView.keyboardDismissMode = environment.keyboardDismissMode
			}
		}
		onRefreshHandler = environment.onRefresh
		if isViewLoaded, (environment.onRefresh != nil) != (collectionView.refreshControl != nil) {
			syncRefreshControlAttachment()
		}

		if abs(externalBottomSafeAreaInset - environment.bottomSafeAreaInset) > 0.5 {
			externalBottomSafeAreaInset = environment.bottomSafeAreaInset
			if isViewLoaded { syncBottomSafeAreaIfNeeded() }
		}

		if !hasAppliedInitialHostState {
			lastHandledScrollToTopTick = environment.scrollToTopTick
			lastHandledRefreshTick = environment.refreshTick
			hasAppliedInitialHostState = true
		} else {
			let refreshChanged = environment.refreshTick != lastHandledRefreshTick
			let scrollChanged = environment.scrollToTopTick != lastHandledScrollToTopTick
			lastHandledRefreshTick = environment.refreshTick
			lastHandledScrollToTopTick = environment.scrollToTopTick
			if environment.isActive && environment.isTabSelected {
				if refreshChanged {
					triggerProgrammaticRefresh()
				} else if scrollChanged {
					scrollToTop(animated: !UIAccessibility.isReduceMotionEnabled)
				}
			}
		}
	}

	@objc dynamic func tearDown() {
		activeRefreshToken = nil
		refreshTask?.cancel()
		refreshTask = nil
		cancelPendingRefreshScrollToTop()
		prefetchCoordinator.cancelAll()
	}

	/// Resting top content offset excluding any temporary `UIRefreshControl` inset expansion.
	var restingTopContentOffsetY: CGFloat {
		-(collectionView.safeAreaInsets.top + collectionView.contentInset.top)
	}

	@objc dynamic func scrollToTop(animated: Bool) {
		cancelPendingRefreshScrollToTop()
		let topOffset = CGPoint(x: -collectionView.adjustedContentInset.left, y: restingTopContentOffsetY)
		collectionView.setContentOffset(topOffset, animated: animated)
	}

	@objc dynamic func triggerProgrammaticRefresh() {
		guard isViewLoaded, onRefreshHandler != nil else { return }
		let animated = !UIAccessibility.isReduceMotionEnabled
		guard activeRefreshToken == nil else {
			scrollToTop(animated: animated)
			return
		}
		cancelPendingRefreshScrollToTop()
		syncRefreshControlAttachment()
		if PlayerPlaybackPreferences.interactionHapticsEnabled {
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
		}
		let refreshHeight = max(refreshControl.bounds.height, 60)
		let targetOffset = CGPoint(
			x: -collectionView.adjustedContentInset.left,
			y: restingTopContentOffsetY - refreshHeight
		)
		refreshControl.beginRefreshing()
		collectionView.setContentOffset(targetOffset, animated: animated)
		handleRefreshControl()
	}

	func didFinishHostUpdate() {
		guard pendingScrollToTopAfterRefresh else { return }
		pendingScrollToTopAfterRefresh = false
		// While the refresh control is collapsing, its completion performs the scroll.
		if !refreshCollapsePending { scrollToRestingTopIfIdle() }
	}

	func resetPaginationGate() {
		lastPaginationKey = nil
	}

	func applyContentRevealTransitionIfNeeded(wasPlaceholderOrEmpty: Bool, hasContent: Bool) {
		guard wasPlaceholderOrEmpty, hasContent else { return }
		collectionView.addContentRevealFade()
	}

	func triggerNearEndPaginationIfNeeded<Key: Hashable>(
		index: Int,
		totalCount: Int,
		key: Key,
		thresholdOffset: Int = 4,
		action: () -> Void
	) {
		guard totalCount > 0 else { return }
		let thresholdIndex = max(0, totalCount - thresholdOffset)
		guard index >= thresholdIndex else { return }
		let boxed = AnyHashable(key)
		guard lastPaginationKey != boxed else { return }
		lastPaginationKey = boxed
		action()
	}

	// MARK: - Subclass Hooks

	@objc dynamic func makeCollectionLayout() -> UICollectionViewLayout {
		UICollectionViewFlowLayout()
	}

	@objc dynamic func contentWidthDidChange(from oldWidth: CGFloat, to newWidth: CGFloat) {}

	@objc dynamic func traitsDidChange() {}

	@objc dynamic func shouldSelectItem(at indexPath: IndexPath) -> Bool { true }

	@objc dynamic func didSelectItem(at indexPath: IndexPath) {}

	@objc dynamic func willDisplayItem(at indexPath: IndexPath) {}

	// MARK: - UICollectionViewDelegate

	func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
		collectionView.deselectItem(at: indexPath, animated: false)
		didSelectItem(at: indexPath)
	}

	func collectionView(
		_ collectionView: UICollectionView,
		shouldSelectItemAt indexPath: IndexPath
	) -> Bool {
		shouldSelectItem(at: indexPath)
	}

	func collectionView(
		_ collectionView: UICollectionView,
		didHighlightItemAt indexPath: IndexPath
	) {
		guard allowsSelectionHighlight,
			  let cell = collectionView.cellForItem(at: indexPath) else { return }
		if UIAccessibility.isReduceMotionEnabled {
			cell.contentView.alpha = 0.82
		} else {
			UIView.animate(withDuration: 0.12) { cell.contentView.alpha = 0.82 }
		}
	}

	func collectionView(
		_ collectionView: UICollectionView,
		didUnhighlightItemAt indexPath: IndexPath
	) {
		guard allowsSelectionHighlight,
			  let cell = collectionView.cellForItem(at: indexPath) else { return }
		if UIAccessibility.isReduceMotionEnabled {
			cell.contentView.alpha = 1.0
		} else {
			UIView.animate(withDuration: 0.16) { cell.contentView.alpha = 1.0 }
		}
	}

	func collectionView(
		_ collectionView: UICollectionView,
		willDisplay cell: UICollectionViewCell,
		forItemAt indexPath: IndexPath
	) {
		willDisplayItem(at: indexPath)
	}

	func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
		cancelPendingRefreshScrollToTop()
	}

	func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
		if !decelerate {
			flushPendingBottomSafeAreaSyncIfIdle()
		}
	}

	func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
		flushPendingBottomSafeAreaSyncIfIdle()
	}

	func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
		// UIRefreshControl reports the end of its inset collapse through this callback.
		guard refreshCollapsePending else { return }
		refreshCollapsePending = false
		scrollToRestingTopIfIdle()
	}

	// MARK: - Private Helpers

	private func syncRefreshControlAttachment() {
		let wantsRefresh = onRefreshHandler != nil
		if wantsRefresh, collectionView.refreshControl !== refreshControl {
			collectionView.refreshControl = refreshControl
		} else if !wantsRefresh, collectionView.refreshControl != nil {
			activeRefreshToken = nil
			refreshTask?.cancel()
			refreshTask = nil
			refreshControl.endRefreshing()
			collectionView.refreshControl = nil
		}
	}

	@objc
	private func handleRefreshControl() {
		guard let onRefreshHandler else {
			refreshControl.endRefreshing()
			return
		}
		refreshTask?.cancel()
		cancelPendingRefreshScrollToTop()
		let token = UUID()
		activeRefreshToken = token
		refreshTask = Task { @MainActor [weak self] in
			guard let self else { return }
			let didPublishNewTop = await onRefreshHandler()
			guard !Task.isCancelled, activeRefreshToken == token else { return }
			activeRefreshToken = nil
			if didPublishNewTop {
				refreshControl.endRefreshing()
				awaitRefreshCollapse()
			} else {
				refreshControl.endRefreshing()
			}
		}
	}

	private func cancelPendingRefreshScrollToTop() {
		pendingScrollToTopAfterRefresh = false
		refreshCollapsePending = false
		refreshScrollGeneration &+= 1
		refreshScrollTask?.cancel()
		refreshScrollTask = nil
	}

	/// The refreshed snapshot and the end of the collapse arrive in either order.
	/// Scroll on whichever comes last, so the collapse never fights a prepended section.
	private func awaitRefreshCollapse() {
		refreshScrollGeneration &+= 1
		let generation = refreshScrollGeneration
		pendingScrollToTopAfterRefresh = true
		refreshCollapsePending = true
		refreshScrollTask?.cancel()
		refreshScrollTask = Task { @MainActor [weak self] in
			// The collapse reports no completion when it runs without animation.
			try? await Task.sleep(for: .milliseconds(500))
			guard let self, !Task.isCancelled, self.refreshScrollGeneration == generation else { return }
			self.pendingScrollToTopAfterRefresh = false
			guard self.refreshCollapsePending else { return }
			self.refreshCollapsePending = false
			self.scrollToRestingTopIfIdle()
		}
	}

	private func scrollToRestingTopIfIdle() {
		guard isViewLoaded,
			  view.window != nil,
			  !collectionView.isTracking,
			  !collectionView.isDragging else { return }
		collectionView.layoutIfNeeded()
		let targetY = restingTopContentOffsetY
		guard abs(collectionView.contentOffset.y - targetY) > 0.5 else { return }
		let animated = !UIAccessibility.isReduceMotionEnabled
		collectionView.setContentOffset(CGPoint(x: -collectionView.adjustedContentInset.left, y: targetY), animated: animated)
	}

	private func syncBottomSafeAreaIfNeeded() {
		let desiredAdditional = CollectionBottomInset.additional(
			required: externalBottomSafeAreaInset, safeArea: view.safeAreaInsets.bottom, applied: additionalSafeAreaInsets.bottom
		)
		guard abs(additionalSafeAreaInsets.bottom - desiredAdditional) > 0.5 else {
			pendingBottomSafeAreaSync = false
			return
		}
		if isViewLoaded, (collectionView.isDragging || collectionView.isDecelerating) {
			pendingBottomSafeAreaSync = true
			return
		}
		pendingBottomSafeAreaSync = false
		additionalSafeAreaInsets.bottom = desiredAdditional
	}

	private func flushPendingBottomSafeAreaSyncIfIdle() {
		guard pendingBottomSafeAreaSync else { return }
		syncBottomSafeAreaIfNeeded()
	}

	private func registerTraitObservers() {
		registerForTraitChanges([
			UITraitHorizontalSizeClass.self,
			UITraitPreferredContentSizeCategory.self,
			UITraitDisplayScale.self,
		]) { (self: UIKitBaseCollectionViewController, _) in
			self.prefetchCoordinator.cancelAll()
			self.collectionView.collectionViewLayout.invalidateLayout()
			self.traitsDidChange()
		}
	}
}

extension CommentFeedContext {
	func environment(_ values: AppServiceEnvironment, coordinator: AppCoordinator?) -> CommentFeedEnvironment {
		CommentFeedEnvironment(
			snapshot: CommentFeedEnvironmentSnapshot(
				colorScheme: values.colorScheme == .dark ? .dark : .light,
				dynamicTypeSize: UIContentSizeCategory(values.dynamicTypeSize),
				horizontalSizeClass: values.horizontalSizeClass == .regular ? .regular : (values.horizontalSizeClass == .compact ? .compact : .unspecified),
				appSurface: values.appSurface,
				layoutDirection: values.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight,
				displayScale: values.displayScale,
				locale: values.locale,
				accessibilityReduceMotion: values.effectiveReduceMotion,
				accessibilityReduceTransparency: values.effectiveReduceTransparency,
				contentFilterRevision: filterRevision,
				collapseFilteredComments: collapseFiltered,
				cloudBlocklistEnabled: blocklistEnabled,
				cloudBlocklistCount: blocklistCount
			),
			coordinator: coordinator,
			openURL: { url in values.openURL(url) }
		)
	}
}

@MainActor
final class FeedGridInteraction: NSObject, UIGestureRecognizerDelegate {
	private weak var list: UICollectionView?
	private var options: () -> ([Int], Int) = { ([], 0) }
	private var refresh: () -> Void = {}
	private var session: FeedGridProfile?
	private var locate: (IndexPath) -> (() -> IndexPath?)? = { _ in nil }
	private var anchor: (() -> IndexPath?)?
	private var fraction: CGFloat = 0
	private var offset: CGFloat = 0
	private var preview: Int?
	private var saved: (profile: FeedGridProfile, value: Int)?
	private let badge = UILabel()

	func install<Section: Hashable & Sendable, Item: Hashable & Sendable>(on list: UICollectionView,
								source: UICollectionViewDiffableDataSource<Section, Item>?,
								options: @escaping () -> ([Int], Int), refresh: @escaping () -> Void) {
		locate = { [weak source] path in
			guard let id = source?.itemIdentifier(for: path) else { return nil }
			return { [weak source] in source?.indexPath(for: id) }
		}
		self.list = list
		self.options = options
		self.refresh = refresh
		let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handle(_:)))
		pinch.delegate = self
		list.addGestureRecognizer(pinch)
		NotificationCenter.default.addObserver(self, selector: #selector(changed), name: FeedGridProfile.changed, object: UserDefaults.standard)
	}

	func tearDown() {
		NotificationCenter.default.removeObserver(self)
		options = { ([], 0) }
		refresh = {}
		badge.removeFromSuperview()
	}

	@objc private func changed() {
		saved = nil
		guard session == nil else { return }
		refresh()
	}

	func columns(width: CGFloat, pane: CGFloat?, automatic: Int) -> Int {
		guard let list else { return automatic }
		let profile = FeedGridProfile.current(list)
		if saved?.profile != profile { saved = (profile, profile.preferred()) }
		let requested = session == profile ? preview : nil
		return profile.resolve(requested ?? saved?.value ?? 0, automatic: automatic, width: width, pane: pane,
							   accessibility: list.traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
	}

	func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		guard let list, FeedGridProfile.current(list).supportsPinch,
			  !list.traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
			  UserDefaults.standard.object(forKey: FeedGridProfile.pinchKey) as? Bool ?? true else { return false }
		let (choices, current) = options()
		return choices.contains { $0 != current }
	}

	@objc private func handle(_ pinch: UIPinchGestureRecognizer) {
		guard let list else { return }
		if update(state: pinch.state, scale: pinch.scale, point: pinch.location(in: list)) {
			pinch.scale = 1
		}
	}

	// Consume relative scale only when crossing a step, so reversing feels immediate at a limit.
	@discardableResult
	func update(state: UIGestureRecognizer.State, scale: CGFloat, point: CGPoint) -> Bool {
		guard let list else { return false }
		let profile = FeedGridProfile.current(list)
		switch state {
		case .began:
			session = profile
			let nearest = list.visibleCells.min {
				hypot($0.center.x - point.x, $0.center.y - point.y) < hypot($1.center.x - point.x, $1.center.y - point.y)
			}.flatMap { list.indexPath(for: $0) }
			anchor = nearest.flatMap(locate)
			if let nearest, let frame = list.cellForItem(at: nearest)?.frame {
				fraction = min(1, max(0, (point.y - frame.minY) / max(1, frame.height)))
				offset = frame.minY + fraction * frame.height - list.contentOffset.y
			}
			return true
		case .changed:
			guard session == profile, scale < 0.84 || scale > 1.19 else { return false }
			let (choices, current) = options()
			let next = scale < 1 ? choices.first { $0 > current } : choices.last { $0 < current }
			guard let next else { return true }
			preview = next
			reflow(list)
			UISelectionFeedbackGenerator().selectionChanged()
			show(next, in: list)
			return true
		case .ended, .cancelled, .failed:
			let value = preview
			preview = nil
			if let value, state == .ended, session == profile, !options().0.isEmpty {
				profile.save(value)
			} else if value != nil {
				reflow(list)
			}
			session = nil
			anchor = nil
		default: break
		}
		return false
	}

	private func reflow(_ list: UICollectionView) {
		UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2,
					   delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
			self.refresh()
			list.layoutIfNeeded()
			guard let path = self.anchor?(), path.section < list.numberOfSections,
				  path.item < list.numberOfItems(inSection: path.section),
				  let frame = list.layoutAttributesForItem(at: path)?.frame else { return }
			let bottom = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
			let y = frame.minY + self.fraction * frame.height - self.offset
			list.contentOffset.y = max(-list.adjustedContentInset.top, min(bottom, y))
		}
	}

	private func show(_ count: Int, in list: UICollectionView) {
		guard let host = list.superview else { return }
		badge.layer.removeAllAnimations()
		badge.text = String(format: String(localized: "%lld columns"), count)
		badge.textAlignment = .center
		badge.backgroundColor = .label.withAlphaComponent(0.85)
		badge.textColor = .systemBackground
		badge.font = .preferredFont(forTextStyle: .headline)
		badge.sizeToFit()
		badge.bounds.size.width += 32
		badge.bounds.size.height += 20
		badge.layer.cornerRadius = 14
		badge.clipsToBounds = true
		badge.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
		host.addSubview(badge)
		badge.alpha = 1
		UIView.animate(withDuration: 0.2, delay: 0.55, options: []) {
			self.badge.alpha = 0
		} completion: { finished in
			if finished { self.badge.removeFromSuperview() }
		}
	}
}

// MARK: - Horizontal swipe to switch tabs/authors

/// A horizontal-dominant pan on a page's content area. Vertical scrolling
/// keeps working: the pan only begins when the touch displacement is
/// clearly horizontal, and touches starting inside a horizontally
/// scrollable subview (rails, carousels, pill bars) or an excluded subtree
/// are ignored.
///
/// Follow-finger notes: beginning is decided from displacement, not
/// instantaneous velocity, so a slow deliberate drag still engages (the
/// old velocity gate failed slow drags outright, leaving only fast
/// flicks). Once begun, touches are cancelled in the content and any
/// vertical feed pan is cancelled, so the page tracks the finger 1:1
/// instead of drifting diagonally with the feed. Reported translation is
/// rebased at begin so the page does not jump by the arbitration distance.
@MainActor
final class HorizontalSwipeSwitcher: NSObject, UIGestureRecognizerDelegate {
	/// +1 for swipe-left (next), -1 for swipe-right (previous).
	var onSwipe: ((Int) -> Void)?
	/// Native follow-finger paging: drag translation while panning, then
	/// release translation+velocity so the host can snap or spring back.
	var onDragChanged: ((CGFloat) -> Void)?
	var onDragEnded: ((CGFloat, CGFloat) -> Void)?
	/// Return true for subtrees that must never start a swipe (e.g. avatar rail).
	var isExcluded: ((UIView) -> Bool)?
	private var touchStart: CGPoint?
	private var beginTranslationX: CGFloat = 0
	private(set) lazy var pan: UIPanGestureRecognizer = {
		let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
		gesture.delegate = self
		gesture.cancelsTouchesInView = true
		gesture.maximumNumberOfTouches = 1
		return gesture
	}()

	func install(on view: UIView) {
		if pan.view !== view { view.addGestureRecognizer(pan) }
	}

	@objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
		guard let view = gesture.view else { return }
		let translation = gesture.translation(in: view)
		let velocity = gesture.velocity(in: view)
		switch gesture.state {
		case .began:
			beginTranslationX = translation.x
			cancelVerticalScrollPans(in: view)
			onDragChanged?(0)
		case .changed:
			onDragChanged?(translation.x - beginTranslationX)
		case .ended:
			let adjusted = translation.x - beginTranslationX
			if let onDragEnded {
				onDragEnded(adjusted, velocity.x)
				return
			}
			guard abs(adjusted) > abs(translation.y) else { return }
			if adjusted <= -60 || velocity.x <= -500 {
				onSwipe?(1)
			} else if adjusted >= 60 || velocity.x >= 500 {
				onSwipe?(-1)
			}
		case .cancelled, .failed:
			onDragEnded?(0, 0)
		default:
			break
		}
	}

	/// The vertical feed tracked simultaneously until horizontal dominance
	/// was proven; stop it now so it cannot drift during the page drag.
	/// Horizontal scrollers (rails/carousels) are left alone.
	private func cancelVerticalScrollPans(in root: UIView) {
		for child in root.subviews {
			if let scroll = child as? UIScrollView, !scroll.isPagingEnabled,
			   scroll.contentSize.height > scroll.bounds.height + 1,
			   scroll.isDragging || scroll.isTracking {
				scroll.isScrollEnabled = false
				scroll.isScrollEnabled = true
			}
			cancelVerticalScrollPans(in: child)
		}
	}

	func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		guard let view = gestureRecognizer.view else { return false }
		if let touchStart {
			let location = pan.location(in: view)
			let dx = location.x - touchStart.x
			let dy = location.y - touchStart.y
			if abs(dx) >= 6, abs(dx) > abs(dy) * 1.15 { return true }
		}
		// Fast flick whose displacement is still small at arbitration time.
		let velocity = pan.velocity(in: view)
		return abs(velocity.x) > 80 && abs(velocity.x) > abs(velocity.y) * 1.5
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard let root = gestureRecognizer.view, var view = touch.view else { return false }
		while view !== root {
			if isExcluded?(view) == true { return false }
			if view is UISlider || view is UISwitch || view is UISegmentedControl { return false }
			if let scroll = view as? UIScrollView,
			   scroll.contentSize.width > scroll.bounds.width + 1,
			   scroll.contentSize.height <= scroll.bounds.height + 1 {
				// A purely horizontal scroller (rail/carousel) owns this touch.
				return false
			}
			guard let parent = view.superview else { break }
			view = parent
		}
		touchStart = touch.location(in: root)
		return true
	}

	func gestureRecognizer(
		_ gestureRecognizer: UIGestureRecognizer,
		shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
	) -> Bool {
		// Let the vertical feed keep tracking until we win on horizontal dominance.
		other is UIPanGestureRecognizer
	}
}

extension UIViewController {
	/// Registers the largest visible scroll view under `root` as the bottom
	/// content scroll view so the iOS 26 tab bar can minimize on scroll.
	/// Call again whenever the active child page changes.
	func registerBottomContentScrollView(in root: UIView) {
		guard #available(iOS 26.0, *) else { return }
		var best: UIScrollView?
		var bestArea: CGFloat = 0
		func walk(_ view: UIView) {
			for child in view.subviews where !child.isHidden && child.alpha > 0.01 {
				if let scroll = child as? UIScrollView, !scroll.isPagingEnabled,
				   scroll.contentSize.width <= scroll.bounds.width * 1.5,
				   scroll.bounds.height > 120 {
					// The page feed is the big vertical scroller; rails are
					// short, paging containers and carousels scroll sideways.
					// Rank by visible area so an off-screen neighbor page in
					// a pager never wins over the settled page.
					let visible = root.bounds.isEmpty
						? scroll.bounds
						: scroll.convert(scroll.bounds, to: root).intersection(root.bounds)
					let area = visible.isNull ? 0 : visible.width * visible.height
					if area > bestArea {
						best = scroll
						bestArea = area
					}
				}
				walk(child)
			}
		}
		walk(root)
		if let best { setContentScrollView(best, for: .bottom) }
	}
}
