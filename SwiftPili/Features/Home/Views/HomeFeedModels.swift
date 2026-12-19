import UIKit

enum HomeFeedItemIdentifier: Hashable, Sendable {
    case int(Int)
    case string(String)
    case uuid(UUID)
    case custom(String)

    init<ID: Hashable>(_ id: ID) {
        if let value = id as? Int {
            self = .int(value)
        } else if let value = id as? String {
            self = .string(value)
        } else if let value = id as? UUID {
            self = .uuid(value)
        } else {
            self = .custom(String(reflecting: id))
        }
    }
}

struct HomeFeedItemData: Identifiable, Equatable, Sendable {
    let id: HomeFeedItemIdentifier
    let title: String
    let sources: VideoCoverSources
    let duration: Int
    let ownerName: String
    let viewCount: Int
    var rank: Int?
    let routeTarget: VideoRouteTarget?
    var ownerMid: Int?
    var ownerFace: String?
    var editorialNote: String? = nil
    var achievementBadge: String? = nil

    init(
        id: HomeFeedItemIdentifier,
        title: String,
        sources: VideoCoverSources,
        duration: Int,
        ownerName: String,
        viewCount: Int,
        rank: Int? = nil,
        routeTarget: VideoRouteTarget?,
        ownerMid: Int? = nil,
        ownerFace: String? = nil,
        editorialNote: String? = nil,
        achievementBadge: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sources = sources
        self.duration = duration
        self.ownerName = ownerName
        self.viewCount = viewCount
        self.rank = rank
        self.routeTarget = routeTarget
        self.ownerMid = ownerMid
        self.ownerFace = ownerFace
        self.editorialNote = editorialNote
        self.achievementBadge = achievementBadge
    }

    var resolvedAID: Int? {
        if case .aid(let aid) = routeTarget?.videoID, aid > 0 {
            return aid
        }
        if case .int(let aid) = id, aid > 0 {
            return aid
        }
        return nil
    }

    var resolvedBVID: String? {
        if case .bvid(let bvid) = routeTarget?.videoID, !bvid.isEmpty {
            return bvid
        }
        return nil
    }
}

typealias HomeFeedSectionData = VideoFeedSection<HomeFeedItemData>

@MainActor
struct HomeFeedConfiguration {
    let sections: [HomeFeedSectionData]
    let contentRevision: UInt64?
    let layoutMode: HomeLayoutMode
    let showsHero: Bool
    let coverPresentation: CoverPresentation
    let placeholderCount: Int
    let placeholderLabel: String
    let heroBadge: String
    let topInset: CGFloat
    let onLastAppear: () -> Void
    let onSelectVideo: (VideoRouteTarget) -> Void
}

enum HomeFeedSectionKey: Hashable, Sendable {
    case hero
    case feed(UInt64)
    case skeletonHero
    case skeletonCards
}

enum HomeFeedCellKey: Hashable, Sendable {
    case hero(HomeFeedItemIdentifier)
    case gridCard(HomeFeedItemIdentifier)
    case rowCard(HomeFeedItemIdentifier)
    case skeletonHero
    case skeletonGrid(Int)
    case skeletonRow(Int)
}

struct HomeFeedMargins: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var divided = false
    var spacing = AppSpacing.column

    @MainActor
    init(in view: UIView, width: CGFloat, inset: CGFloat) {
        let origin = view.bounds.minX + view.safeAreaInsets.left + inset
        self.init(width: width, division: view.activeVerticalDivision?.offsetBy(dx: -origin, dy: 0))
    }

    // Coordinates are relative to the safe content area, excluding page margins.
    init(width: CGFloat, division: CGRect?) {
        guard let division, division.maxX > 0, division.minX < width else { return }
        let leftPane = division.minX
        let rightPane = width - division.maxX
        let gutter = AppSpacing.column
        if min(leftPane, rightPane) < 180 {
            if leftPane < rightPane { left = division.maxX + gutter }
            else { right = width - division.minX + gutter }
        } else {
            // Align equal-width columns around the actual fold, including asymmetric safe areas.
            let half = min(leftPane, rightPane)
            left = leftPane - half
            right = rightPane - half
            spacing = max(gutter, division.width + AppSpacing.xs)
            divided = true
        }
    }

    func contentWidth(_ width: CGFloat) -> CGFloat { max(1, width - left - right) }

    // The home feed uses the full safe width. Other feeds keep symmetric panes.
    func homeWidth(_ width: CGFloat) -> CGFloat { divided ? max(1, width) : contentWidth(width) }

    func homePane(width: CGFloat, leading: Bool, rtl: Bool) -> CGFloat {
        let extra = leading != rtl ? left : right
        return max(1, (contentWidth(width) - spacing) / 2 + extra)
    }

    func homeColumn(width: CGFloat, count: Int, item: Int, rtl: Bool) -> CGFloat {
        guard divided, count >= 2, count.isMultiple(of: 2) else { return columnWidth(width: width, count: count) }
        let pane = homePane(width: width, leading: item % count < count / 2, rtl: rtl)
        return FeedColumnPolicy.columnWidth(availableWidth: pane, count: count / 2, spacing: AppSpacing.column)
    }

    func columnWidth(width: CGFloat, count: Int) -> CGFloat {
        if divided && count == 4 {
            return max(0, (width - spacing - 2 * AppSpacing.column) / 4)
        }
        return FeedColumnPolicy.columnWidth(availableWidth: width, count: count, spacing: spacing)
    }
}

enum HomeHeroLayoutMetrics {
    static let heroToFeedSpacing: CGFloat = AppSpacing.heroToFeed
    static func wideCoverFraction(width: CGFloat, divided: Bool, gutter: CGFloat = AppSpacing.column) -> CGFloat {
        guard width > 0, width.isFinite else { return 0.5 }
        return divided ? max(0, (width - gutter) / (2 * width)) : 0.58
    }

    static func textWidth(width: CGFloat, coverWidth: CGFloat, divided: Bool, gutter: CGFloat = AppSpacing.column) -> CGFloat {
        let gap = divided ? gutter : AppSpacing.heroToFeed
        return max(1, (width - coverWidth - gap).rounded(.down))
    }

    static func coverBoxSize(
        containerWidth: CGFloat,
        isWide: Bool,
        divided: Bool = false,
        gutter: CGFloat = AppSpacing.column,
        paneWidth: CGFloat? = nil,
        presentation: CoverPresentation
    ) -> CGSize {
        let width: CGFloat = if isWide {
            paneWidth ?? max(1, (containerWidth * wideCoverFraction(width: containerWidth, divided: divided, gutter: gutter)).rounded(.down))
        } else {
            max(1, containerWidth.rounded())
        }
        return CGSize(
            width: width,
            height: max(1, presentation.height(forWidth: width))
        )
    }
}
