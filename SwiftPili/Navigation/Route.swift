import Foundation
import Observation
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
	case subscriptions
	case myBangumi
	case history
	case following(mid: Int?)
	case followers(mid: Int?)
	case watchLater
	case downloads
	case offlinePlayer(String, zoom: RouteZoomSource = .none)
	case offlinePager(OfflinePortraitPagingContext, zoom: RouteZoomSource = .none)
	case messages
	case minePage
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
			 .userSpace, .search, .favorites, .subscriptions, .myBangumi, .favoriteDetail, .history, .following,
			 .followers, .watchLater, .downloads, .messages, .minePage, .commentThread:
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
		case .search, .favorites, .subscriptions, .myBangumi, .favoriteDetail, .history, .following,
			 .followers, .watchLater, .downloads, .messages, .minePage, .userSpace:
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
			id: "sidebar.subscriptions", titleKey: "Subscriptions", systemImage: "bookmark.fill",
			parentTab: .mine, root: .subscriptions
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
	static func make(
		sidebar: Bool,
		phoneItems: [BottomTabItem] = BottomTabPreferences.shared.visibleItems,
		controller: @escaping (SidebarSelection) -> UIViewController
	) -> [UITab] {
		func root(_ item: AppTab) -> UITab {
			UITab(
				title: NSLocalizedString(item.titleKey, comment: ""),
				image: UIImage(systemName: item.systemImage),
				identifier: item.sidebarCustomizationID
			) { _ in controller(.tab(item)) }
		}

		if !sidebar {
			// Phone bottom bar is generated from the user's pool preferences.
			return phoneItems.map { item in
				if item == .search {
					let search = UISearchTab { _ in controller(.tab(.search)) }
					search.userInfo = AppTab.search.sidebarCustomizationID
					return search
				}
				let tab = UITab(
					title: NSLocalizedString(item.titleKey, comment: ""),
					image: UIImage(systemName: item.systemImage),
					identifier: item.tabIdentifier
				) { _ in controller(item.selection) }
				tab.accessibilityIdentifier = item.tabIdentifier
				return tab
			}
		}

		var tabs = AppTab.browse.map { root($0) }
		if sidebar {
			let shortcuts: [Route] = [.history, .watchLater, .favorites, .downloads]
			let rows = SidebarDestination.myContent
			let ordered = shortcuts.compactMap { route in rows.first { $0.root == route } }
				+ rows.filter { !shortcuts.contains($0.root) }
			let children = ordered.map { row in
				let tab = UITab(
					title: "",
					image: UIImage(systemName: row.systemImage),
					identifier: row.id
				) { _ in controller(.row(row)) }
				tab.accessibilityLabel = NSLocalizedString(row.titleKey, comment: "")
				tab.accessibilityIdentifier = row.id
				tab.preferredPlacement = shortcuts.contains(row.root) ? .default : .optional
				return tab
			}
			// Each row owns its navigation controller. A selectable group can
			// keep showing the profile controller after UIKit selects its child.
			tabs.append(contentsOf: children)
			let mine = root(.mine)
			mine.preferredPlacement = .sidebarOnly
			tabs.append(mine)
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
		tabs.first { self.selection(for: $0) == selection }
	}
}

// MARK: - Customizable phone bottom bar

/// Pool of destinations that can appear in the phone bottom bar. The first
/// five are the classic root tabs; the rest are library pages that used to
/// live only behind Mine / the sidebar.
enum BottomTabItem: String, CaseIterable, Hashable, Sendable {
	case home, dynamics, live, mine, search
	case bangumi, subscriptions, history, favorites, watchLater

	var titleKey: String {
		switch self {
		case .home: "Home"
		case .dynamics: "Moments"
		case .live: "Live"
		case .mine: "Mine"
		case .search: "Search"
		case .bangumi: "My Bangumi"
		case .subscriptions: "Subscriptions"
		case .history: "History"
		case .favorites: "Favorites"
		case .watchLater: "Watch Later"
		}
	}

	var systemImage: String {
		switch self {
		case .home: "house.fill"
		case .dynamics: "bolt.horizontal.fill"
		case .live: "play.tv.fill"
		case .mine: "person.fill"
		case .search: "magnifyingglass"
		case .bangumi: "play.square.stack.fill"
		case .subscriptions: "bookmark.fill"
		case .history: "clock.arrow.circlepath"
		case .favorites: "star.fill"
		case .watchLater: "clock.fill"
		}
	}

	var sidebarRow: SidebarDestination? {
		let root: Route? = switch self {
		case .bangumi: .myBangumi
		case .subscriptions: .subscriptions
		case .history: .history
		case .favorites: .favorites
		case .watchLater: .watchLater
		case .home, .dynamics, .live, .mine, .search: nil
		}
		guard let root else { return nil }
		return SidebarDestination.myContent.first { $0.root == root }
	}

	var appTab: AppTab? {
		switch self {
		case .home: .home
		case .dynamics: .dynamics
		case .live: .live
		case .mine: .mine
		case .search: .search
		case .bangumi, .subscriptions, .history, .favorites, .watchLater: nil
		}
	}

	var selection: SidebarSelection {
		if let appTab { return .tab(appTab) }
		// Pool rows always resolve; fall back to Mine if the catalog changes.
		return sidebarRow.map(SidebarSelection.row) ?? .tab(.mine)
	}

	/// Matches the sidebar row identifier for pool items so compact and
	/// sidebar presentations share one tab identity.
	var tabIdentifier: String {
		appTab?.sidebarCustomizationID ?? sidebarRow?.id ?? "bottom-tab.\(rawValue)"
	}

	static let defaultVisible: [BottomTabItem] = [.home, .dynamics, .live, .mine, .search]
}

@MainActor
@Observable
final class BottomTabPreferences {
	static let orderDefaultsKey = "bottom_tab_order_v1"
	static let hiddenDefaultsKey = "bottom_tab_hidden_v1"
	static let changedNotification = Notification.Name("BottomTabPreferences.changed")
	static let shared = BottomTabPreferences()

	private(set) var orderedItems: [BottomTabItem]
	private(set) var hiddenItems: Set<BottomTabItem>
	@ObservationIgnored private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		var order: [BottomTabItem] = []
		var seen: Set<BottomTabItem> = []
		for raw in defaults.stringArray(forKey: Self.orderDefaultsKey) ?? [] {
			if let item = BottomTabItem(rawValue: raw), seen.insert(item).inserted { order.append(item) }
		}
		for item in BottomTabItem.allCases where seen.insert(item).inserted { order.append(item) }
		orderedItems = order
		if let saved = defaults.stringArray(forKey: Self.hiddenDefaultsKey) {
			hiddenItems = Set(saved.compactMap(BottomTabItem.init(rawValue:)))
		} else {
			hiddenItems = Set(BottomTabItem.allCases).subtracting(BottomTabItem.defaultVisible)
		}
		hiddenItems.remove(.home)
	}

	/// Home always stays: it is the anchor tab and can never be hidden.
	var visibleItems: [BottomTabItem] {
		let visible = orderedItems.filter { $0 == .home || !hiddenItems.contains($0) }
		return visible.isEmpty ? [.home] : visible
	}

	func isVisible(_ item: BottomTabItem) -> Bool { item == .home || !hiddenItems.contains(item) }

	func canHide(_ item: BottomTabItem) -> Bool { item != .home }

	func setVisible(_ visible: Bool, for item: BottomTabItem) {
		guard item != .home else { return }
		if visible { hiddenItems.remove(item) } else { hiddenItems.insert(item) }
		persist()
	}

	func move(fromOffsets source: IndexSet, toOffset destination: Int) {
		guard !source.isEmpty, source.allSatisfy(orderedItems.indices.contains),
			  (0...orderedItems.count).contains(destination) else { return }
		let moving = source.map { orderedItems[$0] }
		var remaining = orderedItems.enumerated().compactMap { source.contains($0.offset) ? nil : $0.element }
		remaining.insert(contentsOf: moving, at: destination - source.count(in: 0..<destination))
		orderedItems = remaining
		persist()
	}

	func resetToDefault() {
		orderedItems = BottomTabItem.allCases
		hiddenItems = Set(BottomTabItem.allCases).subtracting(BottomTabItem.defaultVisible)
		persist()
	}

	private func persist() {
		defaults.set(orderedItems.map(\.rawValue), forKey: Self.orderDefaultsKey)
		defaults.set(hiddenItems.map(\.rawValue).sorted(), forKey: Self.hiddenDefaultsKey)
		NotificationCenter.default.post(name: Self.changedNotification, object: self)
	}
}
