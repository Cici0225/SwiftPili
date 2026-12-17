import SwiftUI
import UIKit

@MainActor
struct UIKitHostEnvironment {
    var isActive: Bool = true
    var isTabSelected: Bool = true
    var scrollToTopTick: Int = 0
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

    var currentContentWidth: CGFloat = FeedWidth.seed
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
    private var lastHandledScrollToTopTick = 0
    private var hasAppliedInitialHostState = false

    private var onRefreshHandler: (@MainActor () async -> Bool)?
    private var activeRefreshToken: UUID?
    private var refreshTask: Task<Void, Never>?
    private var pendingScrollToTopAfterRefresh = false
    private var pendingBottomSafeAreaSync = false
    private var refreshScrollGeneration: UInt64 = 0
    private var refreshScrollTask: Task<Void, Never>?
    private var lastPaginationKey: AnyHashable?

    var layoutHorizontalInset: CGFloat { UIKitFeedLayoutMetrics.horizontalInset }
    var allowsSelectionHighlight: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        edgesForExtendedLayout = .all
        extendedLayoutIncludesOpaqueBars = true
        view.backgroundColor = .clear

        collectionView.translatesAutoresizingMaskIntoConstraints = false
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
        guard measured > 1, abs(measured - currentContentWidth) > 0.5 else { return }

        let oldWidth = currentContentWidth
        currentContentWidth = measured
        contentWidthDidChange(from: oldWidth, to: measured)
    }

    func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
        isHostActive = environment.isActive
        isHostTabSelected = environment.isTabSelected
        let targetScrollsToTop = environment.isActive && environment.isTabSelected
        if collectionView.scrollsToTop != targetScrollsToTop {
            collectionView.scrollsToTop = targetScrollsToTop
        }
        if collectionView.keyboardDismissMode != environment.keyboardDismissMode {
            collectionView.keyboardDismissMode = environment.keyboardDismissMode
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
            hasAppliedInitialHostState = true
        } else if environment.scrollToTopTick != lastHandledScrollToTopTick {
            lastHandledScrollToTopTick = environment.scrollToTopTick
            if environment.isActive && environment.isTabSelected {
                scrollToTop(animated: !UIAccessibility.isReduceMotionEnabled)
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

    func didFinishHostUpdate() {
        guard pendingScrollToTopAfterRefresh else { return }
        pendingScrollToTopAfterRefresh = false
        scheduleSettledRefreshScrollToTop(afterSnapshot: true)
    }

    func resetPaginationGate() {
        lastPaginationKey = nil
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
                pendingScrollToTopAfterRefresh = true
                refreshControl.endRefreshing()
                // Fallback if SwiftUI already flushed the new snapshot synchronously before returning.
                scheduleSettledRefreshScrollToTop(afterSnapshot: false)
            } else {
                refreshControl.endRefreshing()
            }
        }
    }

    private func cancelPendingRefreshScrollToTop() {
        pendingScrollToTopAfterRefresh = false
        refreshScrollGeneration &+= 1
        refreshScrollTask?.cancel()
        refreshScrollTask = nil
    }

    private func scheduleSettledRefreshScrollToTop(afterSnapshot: Bool) {
        refreshScrollGeneration &+= 1
        let generation = refreshScrollGeneration
        refreshScrollTask?.cancel()
        refreshScrollTask = Task { @MainActor [weak self] in
            // Wait for SwiftUI to commit the refreshed diffable snapshot (if not yet applied)
            // and for UIRefreshControl.endRefreshing() to collapse its top inset.
            let initialDelayMs = afterSnapshot ? 60 : 120
            try? await Task.sleep(for: .milliseconds(initialDelayMs))
            guard let self, !Task.isCancelled, self.refreshScrollGeneration == generation else { return }
            self.pendingScrollToTopAfterRefresh = false
            self.scrollToRestingTopIfIdle()

            // Follow-up check after UIRefreshControl's ~0.3s collapse animation settles
            // in case UIKit's collapse offset clashed with the newly prepended top section.
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, self.refreshScrollGeneration == generation else { return }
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
