import UIKit

@MainActor
final class HomeFeedCollectionViewController: UIKitBaseCollectionViewController, ZoomTransitionSourceProviding {
    let zoomRegistry = ZoomSourceRegistry<HomeFeedItemIdentifier>()

    func zoomTransitionSourceView(for token: UUID) -> UIView? {
        zoomRegistry.resolve(token: token) { [weak self] itemID in
            guard let self, let dataSource else { return nil }
            let indexPath = dataSource.indexPath(for: .hero(itemID))
                ?? dataSource.indexPath(for: .gridCard(itemID))
                ?? dataSource.indexPath(for: .rowCard(itemID))
            guard let indexPath,
                  let cell = collectionView.cellForItem(at: indexPath) else { return nil }
            return (cell as? ZoomCoverCellProviding)?.zoomCoverView ?? cell.contentView
        }
    }
    struct PaginationTriggerKey: Hashable {
        let count: Int
        let lastID: HomeFeedItemIdentifier?
    }

    var dataSource: UICollectionViewDiffableDataSource<HomeFeedSectionKey, HomeFeedCellKey>?
    var currentSections: [HomeFeedSectionKey] = []

    var rawSections: [HomeFeedSectionData] = []
    private var lastContentRevision: UInt64?
    var balancedSections: [HomeFeedSectionData] = []
    var itemByID: [HomeFeedItemIdentifier: HomeFeedItemData] = [:]
    var itemIndexByID: [HomeFeedItemIdentifier: Int] = [:]
    var orderedItemIDs: [HomeFeedItemIdentifier] = []
    var hasGridEditorialNotes = false

    var layoutMode: HomeLayoutMode = .grid
    var showsHero = true
    var coverPresentation = CoverPresentation(aspect: .current, display: .current)
    var placeholderCount = 0
    var placeholderLabel = ""
    var heroBadge = String(localized: "Recommend")
    var topInset: CGFloat = UIKitFeedLayoutMetrics.topInset

    var onLastAppear: () -> Void = {}
    var onSelectVideo: (VideoRouteTarget) -> Void = { _ in }

    private var geometryTask: Task<Void, Never>?
    private struct ReadingAnchor {
        let id: HomeFeedItemIdentifier
        let fraction: CGFloat
    }
    private var pendingAnchor: ReadingAnchor?

    private func captureReadingPosition() {
        guard pendingAnchor == nil, isViewLoaded, !refreshControl.isRefreshing,
              !collectionView.isTracking, !collectionView.isDecelerating else { return }
        let top = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard top > 1 else { return }
        for path in collectionView.indexPathsForVisibleItems.sorted() {
            guard let frame = collectionView.cellForItem(at: path)?.frame,
                  frame.height > 0, frame.maxY > top, let id = itemIdentifier(at: path) else { continue }
            pendingAnchor = ReadingAnchor(id: id, fraction: max(0, (top - frame.minY) / frame.height))
            return
        }
    }

    private func restoreReadingPosition() {
        guard let anchor = pendingAnchor else { return }
        pendingAnchor = nil
        guard !collectionView.isTracking, !collectionView.isDecelerating, !refreshControl.isRefreshing,
              let source = dataSource, itemByID[anchor.id] != nil else { return }
        let key: HomeFeedCellKey = showsHero && orderedItemIDs.first == anchor.id
            ? .hero(anchor.id) : (layoutMode == .grid ? .gridCard(anchor.id) : .rowCard(anchor.id))
        guard let path = source.indexPath(for: key) else { return }
        UIView.performWithoutAnimation {
            collectionView.layoutIfNeeded()
            guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return }
            let top = -collectionView.adjustedContentInset.top
            let bottom = collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height
            collectionView.contentOffset.y = max(top, min(bottom, frame.minY + frame.height * anchor.fraction + top))
        }
    }

    override var layoutHorizontalInset: CGFloat { adaptiveFeedInset }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let safeWidth = view.safeAreaLayoutGuide.layoutFrame.width
        if abs(safeWidth - layoutHorizontalInset * 2 - currentContentWidth) > 0.5 {
            captureReadingPosition()
        }
    }

    private(set) var margins = HomeFeedMargins(width: 0, division: nil)
    var divided: Bool { margins.divided }
    var feedWidth: CGFloat { margins.homeWidth(currentContentWidth) }
    var rtl: Bool { collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft }
    func coverPane(_ width: CGFloat) -> CGFloat? {
        divided ? margins.homePane(width: width, leading: false, rtl: rtl) : nil
    }
    var leadingInset: CGFloat {
        layoutHorizontalInset + (divided ? 0 : (rtl ? margins.right : margins.left))
    }
    var trailingInset: CGFloat {
        layoutHorizontalInset + (divided ? 0 : (rtl ? margins.left : margins.right))
    }

    private func narrowPane(_ width: CGFloat) -> CGFloat? {
        divided ? (margins.contentWidth(width) - margins.spacing) / 2 : nil
    }

    func columns(for width: CGFloat) -> Int {
        let narrow = divided && margins.columnWidth(width: margins.contentWidth(width), count: 4) < 160
        if layoutMode == .grid {
            let automatic = narrow ? 2 : FeedColumnPolicy.homeGridColumns(width: width, divided: divided, traits: traitCollection)
            return gridInteraction.columns(width: width, pane: narrowPane(width), automatic: automatic)
        }
        if narrow { return 2 }
        return FeedColumnPolicy.homeColumns(.videoRow, width: width, divided: divided,
                                            accessibility: traitCollection.preferredContentSizeCategory.isAccessibilityCategory)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let next = HomeFeedMargins(in: collectionView, width: currentContentWidth, inset: layoutHorizontalInset)
        guard margins != next else { return }
        captureReadingPosition()
        margins = next
        prefetchCoordinator.cancelAll()
        collectionView.collectionViewLayout.invalidateLayout()
        scheduleGeometryReconfigure()
    }

    var activeColumnCount: Int { columns(for: feedWidth) }

    func activeColumnWidth(_ path: IndexPath) -> CGFloat {
        margins.homeColumn(width: feedWidth, count: activeColumnCount, item: path.item, rtl: rtl)
    }

    var heroUsesWideRow: Bool {
        usesWideHero(width: feedWidth)
    }

    func usesWideHero(width: CGFloat) -> Bool {
        if divided { return true }
        return !traitCollection.preferredContentSizeCategory.isAccessibilityCategory &&
            FeedColumnPolicy.columnCount(.videoGrid, availableWidth: width) >= 3
    }

    override func makeCollectionLayout() -> UICollectionViewLayout {
        makeHomeLayout()
    }

    private let gridInteraction = FeedGridInteraction()

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDataSource()
        gridInteraction.install(on: collectionView, source: dataSource, options: { [weak self] in
            guard let self, layoutMode == .grid else { return ([], 0) }
            let profile = FeedGridProfile.current(collectionView)
            return (profile.allowed(width: feedWidth, pane: narrowPane(feedWidth)), activeColumnCount)
        }, refresh: { [weak self] in
            guard let self, layoutMode == .grid else { return }
            prefetchCoordinator.cancelAll()
            collectionView.collectionViewLayout.invalidateLayout()
            reconfigureGrid()
        })
        collectionView.prefetchDataSource = self
        applySnapshot(reconfigureItemIDs: [])
    }

    override func contentWidthDidChange(from oldWidth: CGFloat, to newWidth: CGFloat) {
        let oldColumns = columns(for: margins.homeWidth(oldWidth))
        let oldHeroWide = usesWideHero(width: margins.homeWidth(oldWidth))
        let columnsChanged = oldColumns != activeColumnCount
        let heroChanged = oldHeroWide != heroUsesWideRow
        let widthChanged = abs(newWidth - lastReconfiguredWidth) > 1.5
        guard columnsChanged || heroChanged || widthChanged else { return }

        prefetchCoordinator.cancelAll()
        collectionView.collectionViewLayout.invalidateLayout()
        scheduleGeometryReconfigure()
    }

    override func traitsDidChange() {
        captureReadingPosition()
        scheduleGeometryReconfigure()
    }

    func update(_ config: HomeFeedConfiguration) {
        onLastAppear = config.onLastAppear
        onSelectVideo = config.onSelectVideo

        let sectionsChanged: Bool
        if let incomingRev = config.contentRevision, let currentRev = lastContentRevision,
           incomingRev == currentRev {
            sectionsChanged = false
        } else {
            sectionsChanged = config.sections != rawSections
        }
        let layoutChanged = config.layoutMode != layoutMode || config.showsHero != showsHero
        let presentationChanged = config.coverPresentation != coverPresentation
        let placeholderChanged = config.placeholderCount != placeholderCount
            || config.placeholderLabel != placeholderLabel
        let badgeChanged = config.heroBadge != heroBadge
        let topInsetChanged = abs(config.topInset - topInset) > 0.5

        guard sectionsChanged || layoutChanged || presentationChanged
            || placeholderChanged || badgeChanged || topInsetChanged else {
            return
        }

        let previousItems = itemByID
        let previousOrderedIDs = orderedItemIDs
        let previousSectionCounts = balancedSections.map(\.items.count)
        let previousOrderedCount = orderedItemIDs.count

        if sectionsChanged {
            if rawSections.first?.id != config.sections.first?.id { pendingAnchor = nil }
            rawSections = config.sections
        }
        lastContentRevision = config.contentRevision
        layoutMode = config.layoutMode
        showsHero = config.showsHero
        coverPresentation = config.coverPresentation
        placeholderCount = config.placeholderCount
        placeholderLabel = config.placeholderLabel
        heroBadge = config.heroBadge
        topInset = config.topInset

        var didCancelPrefetch = false
        if layoutChanged || presentationChanged || topInsetChanged {
            if layoutChanged || presentationChanged {
                prefetchCoordinator.cancelAll()
                didCancelPrefetch = true
            }
            collectionView.collectionViewLayout.invalidateLayout()
        }

        if sectionsChanged || layoutChanged {
            rebuildIndexCaches()
        }
        if sectionsChanged && !didCancelPrefetch {
            let isAppendOnly: Bool = {
                guard !previousOrderedIDs.isEmpty,
                      orderedItemIDs.count >= previousOrderedIDs.count,
                      orderedItemIDs.starts(with: previousOrderedIDs),
                      balancedSections.count >= previousSectionCounts.count else {
                    return false
                }
                for index in previousSectionCounts.indices {
                    let oldCount = previousSectionCounts[index]
                    let newCount = balancedSections[index].items.count
                    if index < previousSectionCounts.count - 1 {
                        if newCount != oldCount { return false }
                    } else if newCount < oldCount {
                        return false
                    }
                }
                return true
            }()
            if !isAppendOnly {
                prefetchCoordinator.cancelAll()
            }
        }
        if orderedItemIDs.count != previousOrderedCount {
            resetPaginationGate()
        }

        let toReconfigure = changedReconfigureIDs(
            previousItems: previousItems,
            sectionsChanged: sectionsChanged,
            layoutChanged: layoutChanged,
            presentationChanged: presentationChanged,
            badgeChanged: badgeChanged
        )

        if isViewLoaded {
            applySnapshot(
                reconfigureItemIDs: toReconfigure,
                reconfigureSkeletons: orderedItemIDs.isEmpty && (presentationChanged || placeholderChanged)
            )
        }
    }

    override func tearDown() {
        gridInteraction.tearDown()
        geometryTask?.cancel()
        geometryTask = nil
        pendingAnchor = nil
        super.tearDown()
    }

    private func changedReconfigureIDs(
        previousItems: [HomeFeedItemIdentifier: HomeFeedItemData],
        sectionsChanged: Bool,
        layoutChanged: Bool,
        presentationChanged: Bool,
        badgeChanged: Bool
    ) -> Set<HomeFeedItemIdentifier> {
        guard !layoutChanged else { return [] }
        if presentationChanged {
            return Set(orderedItemIDs)
        }
        if !sectionsChanged {
            if showsHero, badgeChanged, let first = orderedItemIDs.first {
                return [first]
            }
            return []
        }
        var toReconfigure = Set<HomeFeedItemIdentifier>()
        for id in orderedItemIDs {
            let isHero = showsHero && id == orderedItemIDs.first
            if let prev = previousItems[id], let current = itemByID[id], prev != current {
                toReconfigure.insert(id)
            } else if badgeChanged && isHero && previousItems[id] != nil {
                toReconfigure.insert(id)
            }
        }
        return toReconfigure
    }

    private func scheduleGeometryReconfigure() {
        geometryTask?.cancel()
        geometryTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            reconfigureGrid()
        }
    }

    private func reconfigureGrid() {
        rebuildIndexCaches()
        applySnapshot(
            reconfigureItemIDs: Set(orderedItemIDs),
            reconfigureSkeletons: orderedItemIDs.isEmpty && placeholderCount > 0
        )
        restoreReadingPosition()
    }
}
