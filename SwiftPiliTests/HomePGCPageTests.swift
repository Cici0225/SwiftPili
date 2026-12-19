import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct HomePGCPageTests {
    @Test func mountedCatalogSwitchLaysOutAtWindowWidth() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = makeModel { type, _, _, _, _, _ in .init(list: [Self.poster(30 + type)], hasNext: 0) }
        var routes: [Route] = []
        let home = HomePageController(model: model, selection: .init(visible: [.ranking, .anime, .movies]),
                                      openMessages: {}, openVideo: { _ in }, navigate: { routes.append($0) }, playAll: { _, _ in })
        defer { home.tearDown(); window.isHidden = true }
        home.applyHostEnvironment(.init(isTabSelected: false))
        home.update(header: .init(visible: [.ranking, .anime, .movies], regular: false, loggedIn: false, badge: nil), layout: .grid)
        window.rootViewController = home
        window.isHidden = false
        window.layoutIfNeeded()
        let ranking = try #require(home.children.first { $0 is HomeChartsPageController })
        let channelHeight = ranking.view.bounds.height
        #expect(channelHeight > window.bounds.height / 2)
        for section in [HomeSection.anime, .movies, .anime] {
            home.select(section)
            home.applyHostEnvironment(.init())
            window.layoutIfNeeded()
            let visible = home.children.filter { !$0.view.isHidden }
            try #require(visible.count == 1)
            let page = try #require(visible.first as? HomePGCPageController)
            await page.loadTask?.value
            window.layoutIfNeeded()
            let bar = try #require(descendants(PGCIndexFilterBar.self, in: page.view).first)
            let list = try #require(page.children.first as? PGCFeedCollectionViewController)
            #expect(page.view.window === window && !list.view.isHidden)
            #expect(abs(page.view.bounds.width - window.bounds.width) < 0.5)
            #expect(abs(page.view.bounds.height - channelHeight) < 0.5)
            let safe = page.view.safeAreaLayoutGuide.layoutFrame
            let filterFrame = bar.convert(bar.bounds, to: page.view)
            #expect(abs(filterFrame.minX - safe.minX) < 0.5 && abs(filterFrame.maxX - safe.maxX) < 0.5)
            #expect(bar.bounds.height >= 38)
            #expect(abs(list.view.frame.minY - bar.frame.maxY) < 0.5)
            #expect(abs(list.view.bounds.width - page.view.bounds.width) < 0.5)
            #expect(list.view.bounds.height > 0)
            let first = IndexPath(item: 0, section: 0)
            try #require(list.collectionView.indexPathsForVisibleItems.contains(first))
            routes.removeAll()
            list.didSelectItem(at: first)
            #expect(routes == [.bangumiDetail(section == .anime ? 31 : 32, zoom: .none)])
        }
    }

    @Test func scheduleAndPostersShareOffsetDivision() {
        let division = CGRect(x: 295, y: 0, width: 40, height: 900)
        let margins = HomeFeedMargins(width: 600, division: division)
        let width = margins.contentWidth(600)
        let columns = FeedColumnPolicy.posterColumns(width: width, divided: margins.divided, accessibility: false)
        #expect(BangumiScheduleCollectionController.scheduleColumns(width: 632, margins: margins) == 2)
        #expect(columns == 4)
        let poster = margins.columnWidth(width: width, count: columns)
        #expect(margins.left + 2 * poster + AppSpacing.column <= division.minX)
        #expect(600 - margins.right - 2 * poster - AppSpacing.column >= division.maxX)
    }

    private typealias Fetch = @MainActor (Int, Int, Int, String?, String?, [String: String]) async throws -> PGCIndexResult

    private func makeModel(
        followed: @escaping @MainActor (Int, Int, Int, Int) async throws -> BangumiFollowResult = { _, _, _, _ in
            .init(list: [], total: 0)
        },
        conditions: @escaping @MainActor (Int) async throws -> PGCIndexConditionResult = { _ in .init() },
        fetch: @escaping Fetch
    ) -> HomeViewModel {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory
        let filters = LocalContentFilterStore(
            storageURL: directory.appendingPathComponent("filters-\(id).json"),
            keyPrefix: id, observesCloudBlocklist: false
        )
        return HomeViewModel(
            fetchFollowedBangumi: followed, followedUserMID: { 99 }, contentFilterStore: filters,
            snapshotStore: HomeFeedSnapshotStore(fileURL: directory.appendingPathComponent("pgc-\(id).json")),
            snapshotAccountScope: { id }, fetchPGCIndexConditions: conditions, fetchPGCIndex: fetch
        )
    }

    private static func poster(_ id: Int) -> PGCIndexResult.PGCItem {
        .init(seasonId: id, title: "Poster \(id)", cover: "", badge: nil, badgeType: nil, order: nil, indexShow: nil)
    }

    private func descendants<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
        root.subviews.compactMap { $0 as? T } + root.subviews.flatMap { descendants(type, in: $0) }
    }

    @Test func movieAdmissionPagingRefreshAndRouting() async throws {
        var pages: [Int] = []
        var rails: [Int] = []
        var routes: [Route] = []
        let model = makeModel(followed: { _, type, _, _ in
            rails.append(type)
            return .init(list: [.init(seasonId: 7, title: "Followed")], total: 1)
        }) { type, page, _, _, _, _ in
            #expect(type == 2)
            pages.append(page)
            return .init(list: [Self.poster(10 + page)], hasNext: page == 1 ? 1 : 0)
        }
        let page = HomePGCPageController(model: model, indexType: 2) { routes.append($0) }
        defer { page.tearDown() }
        page.applyHostEnvironment(.init(isActive: false))
        let list = try #require(page.children.first as? PGCFeedCollectionViewController)
        page.applyHostEnvironment(.init(isTabSelected: false, scrollToTopTick: 2))
        #expect(page.loadTask == nil && !list.collectionView.scrollsToTop)
        #expect(!list.isHostTabSelected && !list.isHostActive)
        #expect(descendants(UIButton.self, in: page.view).allSatisfy { $0.accessibilityLabel != String(localized: "Broadcast Schedule") })
        page.applyHostEnvironment(.init(scrollToTopTick: 2))
        #expect(list.collectionView.numberOfItems(inSection: 0) >= 6)
        await page.loadTask?.value
        #expect(rails == [2] && pages == [1])
        #expect(list.collectionView.scrollsToTop && list.collectionView.refreshControl != nil)
        #expect(list.collectionView.numberOfSections == 2)
        let first = IndexPath(item: 0, section: 1)
        list.didSelectItem(at: .init(item: 0, section: 0))
        list.didSelectItem(at: first)
        #expect(routes == [.bangumiDetail(7, zoom: .none), .bangumiDetail(11, zoom: .none)])
        list.willDisplayItem(at: first)
        list.willDisplayItem(at: first)
        await page.catalogTask?.value
        #expect(pages == [1, 2])
        #expect(list.collectionView.numberOfItems(inSection: 1) == 2)
        let refreshed = await page.refresh()
        #expect(refreshed && rails == [2, 2] && pages == [1, 2, 1])
        #expect(list.collectionView.numberOfItems(inSection: 1) == 1)
        page.applyHostEnvironment(.init(isActive: false, scrollToTopTick: 3))
        list.didSelectItem(at: first)
        list.willDisplayItem(at: first)
        #expect(routes.count == 2 && page.catalogTask == nil)
        page.tearDown()
        page.applyHostEnvironment(.init())
        #expect(page.children.isEmpty && !list.collectionView.scrollsToTop)
    }

    @Test func scheduleIsLazyReusedAndReceivesFollowChanges() async throws {
        var timelines: [Int] = []
        var routes: [Route] = []
        let model = makeModel { _, _, _, _, _, _ in .init(list: [Self.poster(31)], hasNext: 0) }
        let jump = BangumiEpisodeJumpRequest()
        let page = HomePGCPageController(model: model, indexType: 1, fetchTimeline: { type in
            timelines.append(type)
            let episode = TimelineEpisode(seasonId: 42, episodeId: 88, title: "Episode", pubTime: "12:00",
                                          pubTs: 1, published: 1, delay: 0)
            return [.init(date: "12-1", dateTs: 1, dayOfWeek: 1, isToday: 1, episodes: [episode])]
        }, jump: jump) { routes.append($0) }
        defer { page.tearDown() }
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        page.applyHostEnvironment(.init())
        await page.loadTask?.value
        let list = try #require(page.children.first as? PGCFeedCollectionViewController)
        #expect(timelines.isEmpty && page.children.count == 1)
        func select(_ title: String) throws {
            let button = try #require(descendants(UIButton.self, in: page.view).first { $0.accessibilityLabel == title })
            button.sendActions(for: .touchUpInside)
        }
        try select(String(localized: "Broadcast Schedule"))
        let schedule = try #require(page.children.last as? BangumiSchedulePageController)
        await schedule.loadTask?.value
        let episodes = try #require(descendants(UICollectionView.self, in: schedule.view).first)
        #expect(episodes.scrollsToTop && !list.collectionView.scrollsToTop)
        #expect(list.view.superview?.accessibilityElementsHidden == true)
        page.applyHostEnvironment(.init(isTabSelected: false))
        #expect(!episodes.scrollsToTop)
        model.applyBangumiFollowSync(.init(seasonId: 42, isFollowed: true, status: nil, category: .anime,
                                           summary: .init(seasonId: 42, title: "New")))
        page.applyHostEnvironment(.init())
        page.view.layoutIfNeeded()
        episodes.layoutIfNeeded()
        let first = IndexPath(item: 0, section: 0)
        let cell = try #require(episodes.cellForItem(at: first))
        #expect(cell.accessibilityLabel?.contains(String(localized: "Followed")) == true)
        list.didSelectItem(at: first)
        episodes.delegate?.collectionView?(episodes, didSelectItemAt: first)
        #expect(routes == [.bangumiDetail(42, zoom: .none)])
        #expect(jump.peekPreferredEpisodeId(forSeasonId: 42) == 88)
        try select(String(localized: "Catalog"))
        #expect(schedule.view.isHidden && !episodes.scrollsToTop && list.collectionView.scrollsToTop)
        #expect(list.collectionView.numberOfSections == 2)
        try select(String(localized: "Broadcast Schedule"))
        #expect(page.children.last === schedule && timelines == [1])
        page.tearDown()
        #expect(page.children.isEmpty && schedule.children.isEmpty)
    }

    @Test func filterDraftSortAndResetReloadOnlyTheSelectedCatalog() async throws {
        let condition = PGCIndexConditionResult(
            order: [.init(field: "1", name: "Default"), .init(field: "2", name: "Score")],
            filter: [.init(field: "year", name: "Year", values: [
                .init(keyword: "-1", name: "All"), .init(keyword: "2025", name: "2025"),
            ])]
        )
        var requests: [PGCIndexFilterSelection] = []
        let model = makeModel(conditions: { _ in condition }) { type, page, _, order, sort, filters in
            #expect(type == 2 && page == 1)
            requests.append(.init(order: order, sort: sort ?? "0", selectedValues: filters))
            return .init(list: [Self.poster(10)], hasNext: 0)
        }
        let page = HomePGCPageController(model: model, indexType: 2) { _ in }
        defer { page.tearDown() }
        page.applyHostEnvironment(.init())
        await page.loadTask?.value
        let bar = try #require(descendants(PGCIndexFilterBar.self, in: page.view).first)
        let menus = bar.arrangedSubviews.compactMap { ($0 as? UIButton)?.menu }
        let menu = try #require(menus.first)
        let orders = try #require(menu.children.first as? UIMenu)
        let score = try #require(orders.children.last as? UIAction)
        UIButton().sendAction(score)
        await page.catalogTask?.value
        #expect(requests == [.init(), .init(order: "2")])
        let editor = PGCIndexFilterSheet(condition: condition, selection: model.pgcFilterSelection(for: 2)) {}
        func choose(_ title: String) throws {
            let button = try #require(descendants(UIButton.self, in: editor.view).first { $0.configuration?.title == title })
            button.sendActions(for: .touchUpInside)
        }
        try choose("2025")
        try choose("2025")
        #expect(editor.draft.activeFilters.isEmpty)
        try choose("2025")
        try choose(PGCIndexSortDirection.ascending.label)
        #expect(model.pgcFilterSelection(for: 2).activeFilters.isEmpty)
        bar.onSelectionChange?(editor.draft)
        await page.catalogTask?.value
        #expect(requests.last == PGCIndexFilterSelection(order: "2", sort: "1", selectedValues: ["year": "2025"]))
        let reset = try #require(bar.arrangedSubviews.first { $0.accessibilityIdentifier == "pgcIndex.resetFilters" } as? UIButton)
        #expect(!reset.isHidden)
        reset.sendActions(for: .touchUpInside)
        await page.catalogTask?.value
        #expect(requests.count == 4 && requests.last?.isDefault == true && reset.isHidden)
        #expect(model.animeItems.isEmpty && model.pgcFilterSelection(for: 1).isDefault)
    }

    @Test func initialFailureRetriesOnceAndThenShowsEmptyFeedback() async throws {
        var attempts = 0
        let model = makeModel { _, _, _, _, _, _ in
            attempts += 1
            if attempts == 1 { throw URLError(.timedOut) }
            return .init(list: [], hasNext: 0)
        }
        let page = HomePGCPageController(model: model, indexType: 2) { _ in }
        defer { page.tearDown() }
        page.applyHostEnvironment(.init())
        await page.loadTask?.value
        let feedback = try #require(descendants(UIContentUnavailableView.self, in: page.view).first { !$0.isHidden })
        func configuration() -> UIContentUnavailableConfiguration? {
            let config: any UIContentConfiguration = feedback.configuration
            return config as? UIContentUnavailableConfiguration
        }
        #expect(configuration()?.text == String(localized: "Load Failed"))
        let retry = try #require(configuration()?.buttonProperties.primaryAction)
        UIButton().sendAction(retry)
        await page.catalogTask?.value
        #expect(configuration()?.text == String(localized: "No Videos"))
        UIButton().sendAction(retry)
        #expect(page.catalogTask == nil && attempts == 2)
    }

    @Test func initialCatalogWaitsForTheFollowedRailSoItsFirstLayoutIsFinal() async throws {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        let model = makeModel(followed: { _, _, _, _ in
            for await _ in stream { break }
            return .init(list: [.init(seasonId: 7, title: "Followed")], total: 1)
        }) { _, _, _, _, _, _ in .init(list: [Self.poster(11)], hasNext: 0) }
        let page = HomePGCPageController(model: model, indexType: 2) { _ in }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = page
        window.isHidden = false
        defer { page.tearDown(); window.isHidden = true }
        page.applyHostEnvironment(.init())
        let list = try #require(page.children.first as? PGCFeedCollectionViewController)
        for _ in 0..<200 where model.movieItems.isEmpty { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        try #require(!model.movieItems.isEmpty)
        window.layoutIfNeeded()
        // The catalog is known but the rail is not: only placeholders are shown.
        #expect(list.collectionView.numberOfSections == 1)
        #expect(list.collectionView.numberOfItems(inSection: 0) >= 6)
        continuation.yield(())
        await page.loadTask?.value
        window.layoutIfNeeded()
        #expect(list.collectionView.numberOfSections == 2)
        #expect(list.collectionView.numberOfItems(inSection: 1) == 1)
        let poster = IndexPath(item: 0, section: 1)
        let frame = list.collectionView.layoutAttributesForItem(at: poster)?.frame
        #expect(frame != nil)
        window.layoutIfNeeded()
        list.collectionView.layoutIfNeeded()
        #expect(list.collectionView.layoutAttributesForItem(at: poster)?.frame == frame)
    }

    @Test func teardownBeforeAdmissionCancelsAllInitialRequests() async throws {
        let model = makeModel(followed: { _, _, _, _ in
            Issue.record("Retired page fetched followed seasons")
            return .init(list: [], total: 0)
        }, conditions: { _ in
            Issue.record("Retired page fetched conditions")
            return .init()
        }) { _, _, _, _, _, _ in
            Issue.record("Retired page fetched the catalog")
            return .init(list: [], hasNext: 0)
        }
        let page = HomePGCPageController(model: model, indexType: 1) { _ in }
        page.applyHostEnvironment(.init())
        let task = try #require(page.loadTask)
        page.tearDown()
        await task.value
        #expect(task.isCancelled && page.loadTask == nil && page.children.isEmpty)
    }
}
