import Foundation

enum MyBangumiStatusFilter: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case all = 0
    case wantToWatch = 1
    case watching = 2
    case watched = 3

    var id: Int { rawValue }
    var label: String { BangumiFollowStatus(rawValue: rawValue)?.label ?? String(localized: "All") }
}

@MainActor
final class MyBangumiViewModel {
    typealias Item = BangumiFollowResult.FollowedBangumi
    typealias Fetch = @MainActor (Int, BangumiFollowCategory, MyBangumiStatusFilter, Int, Int) async throws -> BangumiFollowResult
    typealias ChangeFollow = @MainActor (Int, BangumiFollowStatus?) async throws -> Void

    private(set) var category: BangumiFollowCategory = .anime
    private(set) var statusFilter: MyBangumiStatusFilter = .all
    private(set) var items: [Item] = []
    private(set) var totalCount = 0
    private(set) var hasMore = false
    private(set) var error: String?
    private(set) var failedPage: Int?
    var isLoading: Bool { loadingPage == 1 }
    var isLoadingMore: Bool { (loadingPage ?? 0) > 1 }
    var awaitingInitialLoad: Bool { (mid ?? 0) > 0 && nextPage == 1 && error == nil }
    var onChange: (() -> Void)?

    private let mid: Int?
    let isCurrent: @MainActor () -> Bool
    private let fetch: Fetch
    private let changeFollow: ChangeFollow
    private let syncCenter: BangumiFollowSyncCenter
    private let notices: AppNoticeCenter
    private let pageSize = 24
    private var nextPage = 1
    private var loadingPage: Int?
    private var generation: UInt64 = 0
    private var pendingEvents: [BangumiFollowSyncEvent] = []

    convenience init(auth: AuthManager = .shared, accounts: AccountManager = .shared) {
        let session = auth.sessionGeneration
        let revision = accounts.identityRevision
        self.init(mid: auth.isLoggedIn ? auth.dedeUserID.flatMap(Int.init) : nil, isCurrent: {
            auth.sessionGeneration == session && accounts.identityRevision == revision
        })
    }

    init(
        mid: Int?, isCurrent: @escaping @MainActor () -> Bool,
        syncCenter: BangumiFollowSyncCenter = .shared,
        notices: AppNoticeCenter = .shared,
        fetch: @escaping Fetch = { mid, category, filter, page, size in
            try await PGCAPI.getFollowedBangumi(mid: mid, type: category.rawValue,
                                                followStatus: filter.rawValue, pn: page, ps: size)
        },
        changeFollow: @escaping ChangeFollow = { id, status in
            if let status {
                try await PGCAPI.updateFollowStatus(seasonId: id, status: status)
            } else {
                try await PGCAPI.unfollowSeason(seasonId: id)
            }
        }
    ) {
        self.mid = mid
        self.isCurrent = isCurrent
        self.syncCenter = syncCenter
        self.notices = notices
        self.fetch = fetch
        self.changeFollow = changeFollow
        syncCenter.addObserver(self) { model, event in model.applySyncEvent(event) }
    }

    func select(category: BangumiFollowCategory, filter: MyBangumiStatusFilter) {
        guard category != self.category || filter != statusFilter else { return }
        self.category = category
        statusFilter = filter
        generation &+= 1
        loadingPage = nil
        pendingEvents.removeAll()
        items = []
        totalCount = 0
        nextPage = 1
        hasMore = false
        error = nil
        failedPage = nil
        onChange?()
    }

    func loadInitial(force: Bool = false) async {
        guard force || (loadingPage == nil && (nextPage == 1 || items.isEmpty)) else { return }
        await load(page: 1)
    }

    func loadMoreIfNeeded(currentItem: Item) async {
        guard error == nil, items.suffix(5).contains(where: { $0.seasonId == currentItem.seasonId }) else { return }
        await loadMore()
    }

    func loadMore() async {
        guard loadingPage == nil, hasMore, failedPage != 1 else { return }
        await load(page: nextPage)
    }

    private func load(page: Int) async {
        guard !Task.isCancelled, isCurrent(), let mid, mid > 0 else { return }
        generation &+= 1
        let request = generation
        let previousTotal = totalCount
        let previousItems = items
        loadingPage = page
        pendingEvents.removeAll()
        error = nil
        failedPage = nil
        onChange?()
        defer {
            if request == generation {
                loadingPage = nil
                pendingEvents.removeAll()
                onChange?()
            }
        }
        do {
            let result = try await fetch(mid, category, statusFilter, page, pageSize)
            guard !Task.isCancelled, request == generation, isCurrent() else { return }
            let incoming = result.list ?? []
            if page == 1 {
                items = FeedCollectionPolicy.replaceDeduplicated(incoming, id: \.seasonId)
            } else {
                // Sync edits have already been shown. Rebase them once against the server total below.
                if !pendingEvents.isEmpty { items = previousItems }
                FeedCollectionPolicy.appendDeduplicated(to: &items, incoming: incoming, id: \.seasonId)
            }
            totalCount = result.total ?? (page == 1 ? items.count : max(previousTotal, items.count))
            nextPage = page + 1
            // A detail-page or menu change made during the request wins over its older snapshot.
            for event in pendingEvents { merge(event) }
            hasMore = incoming.count >= pageSize && (result.total == nil || items.count < totalCount)
        } catch {
            guard !Task.isCancelled, request == generation, isCurrent() else { return }
            self.error = error.localizedDescription
            failedPage = page
            PlayerLog.log("[MyBangumiVM] page \(page) failed: \(error)")
        }
    }

    func updateStatus(for item: Item, to newStatus: BangumiFollowStatus) async {
        await change(item, to: newStatus)
    }

    func unfollow(_ item: Item) async {
        await change(item, to: nil)
    }

    private func change(_ item: Item, to status: BangumiFollowStatus?) async {
        guard isCurrent(), let mid, mid > 0, !Task.isCancelled else { return }
        let source = category
        do {
            try await changeFollow(item.seasonId, status)
            guard isCurrent() else { return }
            let summary = status.map {
                Item(seasonId: item.seasonId, title: item.title, cover: item.cover,
                     newEpShow: item.newEpShow, progressText: item.progressText, followStatus: $0.rawValue,
                     seasonTypeName: item.seasonTypeName, badge: item.badge, isFinish: item.isFinish,
                     totalCount: item.totalCount, lastEpId: item.lastEpId)
            }
            syncCenter.publish(.init(seasonId: item.seasonId, isFollowed: status != nil,
                                     status: status, category: source, summary: summary))
            notices.show(status?.label ?? String(localized: "Unfollowed"), style: .success)
        } catch {
            guard isCurrent(), !Task.isCancelled else { return }
            PlayerLog.log("[MyBangumiVM] follow change failed: \(error)")
            notices.showError(error.localizedDescription)
        }
    }

    func applySyncEvent(_ event: BangumiFollowSyncEvent) {
        guard isCurrent(), (mid ?? 0) > 0, event.category == category else { return }
        if loadingPage != nil { pendingEvents.append(event) }
        merge(event)
        onChange?()
    }

    private func merge(_ event: BangumiFollowSyncEvent) {
        let index = items.firstIndex { $0.seasonId == event.seasonId }
        guard event.isFollowed, statusFilter == .all || event.status?.rawValue == statusFilter.rawValue else {
            if let index {
                items.remove(at: index)
                totalCount = max(0, totalCount - 1)
            }
            return
        }
        guard let summary = event.summary else { return }
        if let index {
            items[index] = summary
        } else {
            items.insert(summary, at: 0)
            totalCount += 1
        }
    }
}
