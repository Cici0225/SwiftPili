import Foundation
import UIKit

struct CommentThreadRouteTarget: Hashable, Sendable {
    let oid: Int
    let type: Int
    let upMid: Int?
    let highlightRpid: Int?
    let root: CommentResult.CommentItem

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.oid == rhs.oid
            && lhs.type == rhs.type
            && lhs.upMid == rhs.upMid
            && lhs.highlightRpid == rhs.highlightRpid
            && lhs.root.rpid == rhs.root.rpid
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(oid)
        hasher.combine(type)
        hasher.combine(upMid)
        hasher.combine(highlightRpid)
        hasher.combine(root.rpid)
    }
}

struct BangumiHistoryEpisode: Hashable, Sendable {
    let id: Int
    let aid: Int?
    let cid: Int?
    let progress: Int
    let duration: Int
    let account: BlocklistManager.AccountSource

    func matchesMedia(id: Int, aid: Int, cid: Int) -> Bool {
        self.id == id
            && (self.aid.map { $0 <= 0 || $0 == aid } ?? true)
            && (self.cid.map { $0 <= 0 || $0 == cid } ?? true)
    }

    var resumeLookup: ServerResumeLookup {
        let (milliseconds, overflow) = progress.multipliedReportingOverflow(by: 1_000)
        guard !overflow else { return .noHistory }
        return .classify(lastPlayTimeMs: progress == -1 ? -1 : milliseconds, duration: TimeInterval(duration))
    }
}

enum Route: Hashable {
    case videoDetail(VideoRouteTarget)
    case liveRoom(Int, zoom: RouteZoomSource = .none)
    case userSpace(Int)
    case search(SearchType, keyword: String?)
    case favorites
    case myBangumi
    case history
    case following(mid: Int?)
    case followers(mid: Int?)
    case watchLater
    case downloads
    case offlinePlayer(String, zoom: RouteZoomSource = .none)
    case offlinePager(OfflinePortraitPagingContext, zoom: RouteZoomSource = .none)
    case messages
    case chat(talkerId: Int, name: String, face: String?)
    case favoriteDetail(Int, String, isSeason: Bool = false)
    case bangumiDetail(Int, zoom: RouteZoomSource = .none)
    case bangumiHistory(Int, episode: BangumiHistoryEpisode, zoom: RouteZoomSource = .none)
    case momentDetail(String)
    case commentThread(CommentThreadRouteTarget)
    case articleReader(Int)
    case musicInfo(MusicDestination)
    case inAppWeb(URL)
}

extension Route {
    static func videoDetail(_ id: VideoID) -> Route {
        .videoDetail(VideoRouteTarget(videoID: id))
    }

    var requiresCoverCloseButton: Bool {
        switch self {
        case .momentDetail, .articleReader, .chat, .musicInfo:
            true
        case .videoDetail, .liveRoom, .bangumiDetail, .bangumiHistory, .offlinePlayer, .offlinePager, .inAppWeb,
             .userSpace, .search, .favorites, .myBangumi, .favoriteDetail, .history, .following,
             .followers, .watchLater, .downloads, .messages, .commentThread:
            false
        }
    }
}

enum AppTab: Hashable, CaseIterable {
    case home
    case dynamics
    case live
    case mine
    case search
}

extension AppTab {
    static let browse: [AppTab] = [.home, .dynamics, .live]

    var titleKey: String {
        switch self {
        case .home: "Home"
        case .dynamics: "Moments"
        case .live: "Live"
        case .mine: "Mine"
        case .search: "Search"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .dynamics: "bolt.horizontal.fill"
        case .live: "play.tv.fill"
        case .mine: "person.fill"
        case .search: "magnifyingglass"
        }
    }

    var sidebarCustomizationID: String {
        switch self {
        case .home: "root-tab.home"
        case .dynamics: "root-tab.dynamics"
        case .live: "root-tab.live"
        case .mine: "root-tab.mine"
        case .search: "root-tab.search"
        }
    }
}

enum VideoID: Hashable, Sendable {
    case aid(Int)
    case bvid(String)

    var queryParam: String {
        switch self {
        case .aid(let id): "aid=\(id)"
        case .bvid(let id): "bvid=\(id)"
        }
    }
}

enum RouteColumn: Hashable, Sendable {
    case content
    case detail

    static func of(_ route: Route) -> RouteColumn {
        switch route {
        case .videoDetail, .liveRoom, .bangumiDetail, .bangumiHistory, .momentDetail, .commentThread,
             .articleReader, .offlinePlayer, .offlinePager, .chat, .musicInfo, .inAppWeb:
            .detail
        case .search, .favorites, .myBangumi, .favoriteDetail, .history, .following,
             .followers, .watchLater, .downloads, .messages, .userSpace:
            .content
        }
    }
}

struct NavigationProjection: Equatable, Sendable {
    var contentStack: [Route]
    var detail: Route?

    static let empty = NavigationProjection(contentStack: [], detail: nil)

    static func project(_ stack: [Route]) -> NavigationProjection {
        var projection = NavigationProjection.empty
        for route in stack {
            switch RouteColumn.of(route) {
            case .content: projection.contentStack.append(route)
            case .detail: projection.detail = route
            }
        }
        return projection
    }

    static func contentStack(from stack: [Route]) -> [Route] {
        Array(stack.prefix { RouteColumn.of($0) == .content })
    }

    // Use absolute indices, not lastIndex(of:), when the same video occurs more than once.
    static func compactOccurrences(from stack: [Route], tab: AppTab) -> [DetailRouteOccurrence] {
        let row = SidebarDestination.unfolded(tab: tab, stack: stack)?.row
        return stack.enumerated().map { depth, route in
            .init(route: route, position: .init(tab: tab, sidebarID: row?.id, depth: depth))
        }
    }

    static func activeDetailRoute(from stack: [Route]) -> Route? {
        guard let route = stack.last, RouteColumn.of(route) == .detail else {
            return nil
        }
        return route
    }
}

struct DetailRouteOccurrence: Hashable {
    let route: Route
    let position: PlayerRoutePosition
}

struct DetailNavigation: Equatable {
    let root: DetailRouteOccurrence
    let path: [DetailRouteOccurrence]

    init?(stack: [Route], tab: AppTab, sidebarID: String?) {
        guard let first = stack.firstIndex(where: { RouteColumn.of($0) == .detail }) else { return nil }
        root = .init(route: stack[first], position: .init(tab: tab, sidebarID: sidebarID, depth: first))
        path = stack.enumerated().dropFirst(first).map { depth, route in
            .init(route: route, position: .init(tab: tab, sidebarID: sidebarID, depth: depth))
        }
    }
}

struct SidebarDestination: Hashable, Sendable, Identifiable {
    let id: String
    let titleKey: String
    let systemImage: String
    let parentTab: AppTab
    let root: Route

    static let myContent: [SidebarDestination] = [
        .init(
            id: "sidebar.favorites", titleKey: "Favorites", systemImage: "star.fill",
            parentTab: .mine, root: .favorites
        ),
        .init(
            id: "sidebar.myBangumi", titleKey: "My Bangumi", systemImage: "play.square.stack.fill",
            parentTab: .mine, root: .myBangumi
        ),
        .init(
            id: "sidebar.history", titleKey: "History", systemImage: "clock.arrow.circlepath",
            parentTab: .mine, root: .history
        ),
        .init(
            id: "sidebar.watchLater", titleKey: "Watch Later", systemImage: "clock.fill",
            parentTab: .mine, root: .watchLater
        ),
        .init(
            id: "sidebar.downloads", titleKey: "Downloads", systemImage: "arrow.down.circle.fill",
            parentTab: .mine, root: .downloads
        ),
        .init(
            id: "sidebar.following", titleKey: "Following", systemImage: "person.2.fill",
            parentTab: .mine, root: .following(mid: nil)
        ),
    ]

    // MARK: - Folding

    static func folded(_ row: SidebarDestination, rowStack: [Route]) -> [Route] {
        [row.root] + rowStack
    }

    static func unfolded(tab: AppTab, stack: [Route]) -> (row: SidebarDestination, rowStack: [Route])? {
        guard let first = stack.first,
              let row = myContent.first(where: { $0.parentTab == tab && $0.root == first })
        else { return nil }
        return (row, Array(stack.dropFirst()))
    }

    static func selected(tab: AppTab, stack: [Route]) -> SidebarDestination? {
        unfolded(tab: tab, stack: stack)?.row
    }
}

enum ShellNavigationPolicy {
    static func showsSidebar(isPad: Bool, isRegularWidth: Bool) -> Bool {
        isPad && isRegularWidth
    }

    static func minimizesTabs(idiom: UIUserInterfaceIdiom, width: UIUserInterfaceSizeClass,
                              verticalBar: Bool) -> Bool {
        idiom == .phone && width == .compact && !verticalBar
    }
}

extension UITraitCollection {
    var shellUsesVerticalBar: Bool {
        #if canImport(UIKit, _version: 9127.0.85)
        if #available(iOS 27.1, *) { return verticalBarEdge != .unspecified }
        #endif
        return false
    }
}

enum SidebarSelection: Hashable, Sendable {
    case tab(AppTab)
    case row(SidebarDestination)
}

@MainActor
enum NativeTabCatalog {
    static func select(_ target: UITab, on controller: UITabBarController) {
        // A group otherwise restores its last child when the profile header is tapped.
        if let group = target as? UITabGroup, group.selectedChild != nil {
            group.selectedChild = nil
        }
        if controller.selectedTab !== target { controller.selectedTab = target }
    }

    static func make(
        sidebar: Bool,
        controller: @escaping (SidebarSelection) -> UIViewController
    ) -> [UITab] {
        func root(_ item: AppTab) -> UITab {
            UITab(
                title: NSLocalizedString(item.titleKey, comment: ""),
                image: UIImage(systemName: item.systemImage),
                identifier: item.sidebarCustomizationID
            ) { _ in controller(.tab(item)) }
        }

        var tabs = AppTab.browse.map { root($0) }
        if sidebar {
            let children = SidebarDestination.myContent.map { row in
                let tab = UITab(
                    title: NSLocalizedString(row.titleKey, comment: ""),
                    image: UIImage(systemName: row.systemImage),
                    identifier: row.id
                ) { _ in controller(.row(row)) }
                tab.preferredPlacement = .optional
                return tab
            }
            if #available(iOS 26.0, *) {
                // Every root tab, including a sidebar-only group, needs a controller.
                let group = UITabGroup(
                    title: String(localized: "My Content"),
                    image: UIImage(systemName: AppTab.mine.systemImage),
                    identifier: AppTab.mine.sidebarCustomizationID,
                    children: children,
                    viewControllerProvider: { _ in controller(.tab(.mine)) }
                )
                group.sidebarAppearance = .rootSection
                group.isSidebarDestination = true
                group.preferredPlacement = .sidebarOnly
                group.allowsReordering = true
                tabs.append(group)
            } else {
                for child in children { child.preferredPlacement = .sidebarOnly }
                tabs.append(contentsOf: children)
                tabs.append(root(.mine))
            }
        } else {
            tabs.append(root(.mine))
        }

        let search = UISearchTab { _ in controller(.tab(.search)) }
        // UIKit owns the search identifier; retain the shell's customization key separately.
        search.userInfo = AppTab.search.sidebarCustomizationID
        tabs.append(search)
        return tabs
    }

    static func selection(for tab: UITab) -> SidebarSelection? {
        if tab is UISearchTab { return .tab(.search) }
        if let item = AppTab.allCases.first(where: { $0.sidebarCustomizationID == tab.identifier }) {
            return .tab(item)
        }
        return SidebarDestination.myContent.first { $0.id == tab.identifier }.map(SidebarSelection.row)
    }

    static func tab(for selection: SidebarSelection, in tabs: [UITab]) -> UITab? {
        for item in tabs {
            if self.selection(for: item) == selection { return item }
            if let group = item as? UITabGroup {
                if let child = tab(for: selection, in: group.children) { return child }
            }
        }
        return nil
    }
}
