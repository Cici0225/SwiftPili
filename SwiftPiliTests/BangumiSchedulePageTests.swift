import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Home broadcast schedule")
struct BangumiSchedulePageTests {
    private typealias Page = BangumiSchedulePageController

    private func day(_ number: Int, today: Bool = false, episodes: [TimelineEpisode] = []) -> PGCTimelineDay {
        .init(date: "12-\(number)", dateTs: number, dayOfWeek: number, isToday: today ? 1 : 0, episodes: episodes)
    }

    private func episode(_ id: Int, season: Int = 7, published: Int = 1, delay: Int = 0) -> TimelineEpisode {
        .init(seasonId: season, episodeId: id, title: "Episode \(id)", pubTime: "12:00", pubTs: 1,
              published: published, delay: delay)
    }

    private func descendants<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.compactMap { $0 as? T } + view.subviews.flatMap { descendants(type, in: $0) }
    }

    private func category(_ value: BangumiTimelineCategory, in page: Page) throws -> UIButton {
        let bar = try #require(descendants(PillBarView<BangumiTimelineCategory>.self, in: page.view).first)
        return try #require(descendants(UIButton.self, in: bar).first { $0.accessibilityLabel == value.title })
    }

    private func feedback(_ collection: UICollectionView) -> UIContentUnavailableConfiguration? {
        guard let view = collection.backgroundView as? UIContentUnavailableView else { return nil }
        let configuration: any UIContentConfiguration = view.configuration
        return configuration as? UIContentUnavailableConfiguration
    }

    @Test("The native category bar keeps a separate selected date per cached week")
    func categoryAndDate() async throws {
        var requests: [Int] = []
        let days = [day(2, today: true, episodes: [episode(1)]), day(1)]
        let page = Page(fetch: { type in requests.append(type); return days }, loadFollowed: { _ in }) { _ in }
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        await page.loadTask?.value
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        let strip = try #require(descendants(BangumiScheduleDayStrip.self, in: page.view).first)
        let buttons = descendants(UIButton.self, in: strip)
        let today = try #require(buttons.first { $0.accessibilityLabel?.contains(String(localized: "Today")) == true })
        let other = try #require(buttons.first { $0 !== today })
        #expect(today.isSelected && !strip.scrollsToTop)
        #expect(collection.numberOfSections == 1)
        other.sendActions(for: .touchUpInside)
        #expect(other.accessibilityTraits.contains(.selected))
        #expect(feedback(collection)?.text == String(localized: "No Releases Scheduled"))
        #expect(feedback(collection)?.secondaryText?.contains("12-1") == true)
        try category(.guochuang, in: page).sendActions(for: .touchUpInside)
        await page.loadTask?.value
        #expect(collection.backgroundView == nil)
        #expect(collection.numberOfSections == 1)
        try category(.anime, in: page).sendActions(for: .touchUpInside)
        await page.loadTask?.value
        #expect(feedback(collection)?.secondaryText?.contains("12-1") == true)
        #expect(requests == [1, 4])
    }

    @Test("Retry and empty-state refresh force both loads; refresh preserves valid dates and falls back to today")
    func feedbackAndRefresh() async throws {
        var calls = 0
        var forces: [Bool] = []
        let week = [day(1), day(2, today: true, episodes: [episode(2)])]
        let page = Page(fetch: { _ in
            calls += 1
            switch calls {
            case 1, 5: throw URLError(.timedOut)
            case 2: return []
            case 3, 4: return week
            default: return [week[1]]
            }
        }, loadFollowed: { forces.append($0) }) { _ in }
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        let refresh = try #require(collection.refreshControl)
        #expect(feedback(collection)?.text == String(localized: "Loading Broadcast Schedule"))
        await page.loadTask?.value
        let failure = try #require(feedback(collection))
        #expect(failure.text == String(localized: "Load Failed"))
        let retry = try #require(failure.buttonProperties.primaryAction)
        UIButton().sendAction(retry)
        await page.loadTask?.value
        #expect(feedback(collection)?.text == String(localized: "No Schedule Available"))
        UIButton().sendAction(retry)
        #expect(page.loadTask == nil)
        refresh.sendActions(for: .valueChanged)
        await page.loadTask?.value
        let strip = try #require(descendants(BangumiScheduleDayStrip.self, in: page.view).first)
        let other = try #require(descendants(UIButton.self, in: strip).first { !$0.isSelected })
        other.sendActions(for: .touchUpInside)
        for _ in 0..<2 {
            refresh.beginRefreshing()
            refresh.sendActions(for: .valueChanged)
            await page.loadTask?.value
            #expect(!refresh.isRefreshing)
            #expect(feedback(collection)?.secondaryText?.contains("12-1") == true)
        }
        refresh.sendActions(for: .valueChanged)
        await page.loadTask?.value
        #expect(collection.backgroundView == nil)
        #expect(collection.numberOfSections == 1)
        #expect(forces == [false, true, true, true, true, true])
    }

    @Test("A late result belongs to its own category and teardown cancels outstanding work")
    func lateResult() async throws {
        let (stream, continuation) = AsyncStream<[PGCTimelineDay]>.makeStream()
        defer { continuation.finish() }
        let page = Page(fetch: { type in
            if type == 1 {
                for await result in stream { return result }
            }
            return []
        }, loadFollowed: { _ in }) { _ in }
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        let anime = try #require(page.loadTask)
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        try category(.guochuang, in: page).sendActions(for: .touchUpInside)
        await page.loadTask?.value
        continuation.yield([day(1, episodes: [episode(1)])])
        await anime.value
        #expect(feedback(collection)?.text == String(localized: "No Schedule Available"))
        try category(.anime, in: page).sendActions(for: .touchUpInside)
        await page.loadTask?.value
        #expect(collection.numberOfSections == 1)
        collection.refreshControl?.sendActions(for: .valueChanged)
        let pending = try #require(page.loadTask)
        collection.refreshControl?.sendActions(for: .valueChanged)
        #expect(page.loadTask == pending)
        page.tearDown()
        await pending.value
        #expect(pending.isCancelled && page.loadTask == nil)
        #expect(collection.delegate == nil && collection.dataSource == nil)
        #expect(page.children.isEmpty)
    }

    @Test("Background snapshots retain the follow badge and scroll-to-top requires both selections")
    func hostSelectionAndFollowedBadge() async throws {
        let days = [day(1, episodes: [episode(1)])]
        let page = Page(fetch: { _ in days }, loadFollowed: { _ in }) { _ in }
        let accent = ScheduleAccentToken(theme: AccentStore.shared.theme, scope: AccentStore.shared.scope)
        page.applyHostEnvironment(.init(isActive: true, isTabSelected: false))
        page.update(followedIDs: [7], accent: accent)
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        defer { page.tearDown() }
        await page.loadTask?.value
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        func showsBadge() throws -> Bool {
            page.view.layoutIfNeeded()
            collection.layoutIfNeeded()
            let cell = try #require(collection.cellForItem(at: .init(item: 0, section: 0)))
            return cell.accessibilityLabel?.contains(String(localized: "Followed")) == true
        }
        #expect(!collection.scrollsToTop)
        #expect(try showsBadge())
        page.applyHostEnvironment(.init(isActive: false, isTabSelected: true))
        page.update(followedIDs: nil, accent: accent)
        #expect(!collection.scrollsToTop)
        #expect(try showsBadge())
        page.applyHostEnvironment(.init(isActive: true, isTabSelected: true))
        page.update(followedIDs: [], accent: accent)
        #expect(collection.scrollsToTop)
        #expect(try showsBadge() == false)
    }

    @Test("A follow list arriving after the schedule updates badges in place without reloading or moving rows")
    func lateFollowedIDsKeepCells() async throws {
        let days = [day(1, episodes: (1...6).map { episode($0, season: $0) })]
        let page = Page(fetch: { _ in days }, loadFollowed: { _ in }) { _ in }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        window.rootViewController = page
        window.isHidden = false
        defer { page.tearDown(); window.isHidden = true }
        await page.loadTask?.value
        window.layoutIfNeeded()
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        collection.layoutIfNeeded()
        let paths = collection.indexPathsForVisibleItems.sorted()
        #expect(!paths.isEmpty)
        let cells = paths.map { collection.cellForItem(at: $0) }
        let frames = cells.map { $0?.frame }
        let offset = collection.contentOffset
        let accent = ScheduleAccentToken(theme: AccentStore.shared.theme, scope: AccentStore.shared.scope)
        page.update(followedIDs: [2], accent: accent)
        // A reload would drop the visible cells until the next layout pass.
        for (path, cell) in zip(paths, cells) {
            let current = try #require(collection.cellForItem(at: path))
            #expect(current === cell)
            #expect(current.accessibilityLabel?.contains(String(localized: "Followed")) == (path.item == 1))
        }
        window.layoutIfNeeded()
        collection.layoutIfNeeded()
        #expect(paths.map { collection.cellForItem(at: $0)?.frame } == frames)
        #expect(collection.contentOffset == offset)
    }

    @Test("Only released episodes set a jump before navigation; invalid seasons do nothing")
    func routing() async throws {
        let items = [episode(12, season: 0), episode(9), episode(10, published: 0), episode(11, delay: 1), episode(0)]
        let days = [day(1, episodes: items)]
        let jump = BangumiEpisodeJumpRequest()
        var routes: [Route] = []
        var preferred: [Int?] = []
        let page = Page(fetch: { _ in days }, loadFollowed: { _ in }, jump: jump) { route in
            routes.append(route)
            preferred.append(jump.peekPreferredEpisodeId(forSeasonId: 7))
        }
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        await page.loadTask?.value
        let collection = try #require(descendants(UICollectionView.self, in: page.view).first)
        #expect(collection.numberOfItems(inSection: 0) == items.count)
        for index in items.indices {
            jump.request(seasonId: 7, episodeId: 99)
            collection.delegate?.collectionView?(collection, didSelectItemAt: .init(item: index, section: 0))
            if items[index].seasonId == 0 {
                #expect(routes.isEmpty)
                #expect(jump.peekPreferredEpisodeId(forSeasonId: 7) == 99)
            }
        }
        #expect(routes == Array(repeating: Route.bangumiDetail(7, zoom: .none), count: 4))
        #expect(preferred == [9, nil, nil, nil])
    }
}
