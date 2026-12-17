import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct UserSpaceCollectionsTests {
    private func collection(_ kind: UserSpaceCollection.Kind = .season) -> UserSpaceCollection {
        UserSpaceCollection(kind: kind, collectionId: 7, mid: 123, name: "Playlist",
                            description: "  Highlights\n", cover: nil, total: 3, recentCount: 0)
    }

    private func archive(_ aid: Int, bvid: String? = nil) -> UserSpaceCollectionArchive {
        UserSpaceCollectionArchive(aid: aid, bvid: bvid, title: "Video \(aid)", pic: nil,
                                   duration: 60, pubdate: nil, stat: .init(view: 42))
    }

    @Test func collectionsObserveModelUntilTeardown() async {
        let model = UserSpaceViewModel()
        let root = UserSpaceCollectionsController(style: .plain)
        root.onRefresh = {}
        root.observeCollections(from: model)
        root.loadViewIfNeeded()

        model.userCollections = [collection()]
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(root.tableView.numberOfRows(inSection: 0) == 1)

        model.userCollections = []
        root.tearDown()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(root.tableView.numberOfRows(inSection: 0) == 1)
    }

    @Test func listUpdatesFeedbackAndCoalescesRefreshes() async throws {
        let root = UserSpaceCollectionsController(style: .plain)
        defer { root.tearDown() }
        root.update(ownerName: "Owner", collections: [], isLoading: true)
        root.loadViewIfNeeded()
        #expect(root.contentUnavailableConfiguration != nil)
        #expect(root.refreshControl == nil)

        root.update(ownerName: "Owner", collections: [collection(), collection(.series)], isLoading: false)
        #expect(root.contentUnavailableConfiguration == nil)
        #expect(root.tableView.numberOfRows(inSection: 0) == 2)
        let cell = root.tableView(root.tableView, cellForRowAt: IndexPath(row: 1, section: 0))
        #expect(cell.accessoryType == .disclosureIndicator)
        #expect(cell.accessibilityLabel?.contains("Playlist, Highlights,") == true)
        let refresh = try #require(root.refreshControl)
        var refreshes = 0
        root.onRefresh = { refreshes += 1 }
        refresh.beginRefreshing()
        refresh.sendActions(for: .valueChanged)
        refresh.sendActions(for: .valueChanged)
        await root.refreshTask?.value
        #expect(refreshes == 1)
        #expect(!refresh.isRefreshing && root.refreshTask == nil)
        root.update(ownerName: "Owner", collections: [], isLoading: false)
        let empty = try #require(root.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        #expect(empty.text == String(localized: "No Collections"))
        #expect(root.refreshControl == nil && root.tableView.numberOfRows(inSection: 0) == 0)
    }

    @Test func detailSendsOneNavigationRequestWithLatestOwner() async throws {
        let root = UserSpaceCollectionsController(style: .plain)
        let navigation = UINavigationController(rootViewController: root)
        let row = IndexPath(row: 0, section: 0)
        let series = collection(.series)
        let video = archive(12, bvid: "BV12")
        root.fetchArchives = { selected, page in
            #expect(selected == series && page == 1)
            return ([video], 1)
        }
        var events: [String] = []
        root.onOpenVideo = { _ in events.append("stale") }
        root.update(ownerName: "First", collections: [series], isLoading: false)
        root.tableView(root.tableView, didSelectRowAt: row)
        let detail = try #require(navigation.topViewController as? UserSpaceCollectionsDetailController)
        detail.loadViewIfNeeded()
        await detail.loadTask?.value
        #expect(detail.navigationItem.rightBarButtonItem != nil)
        root.update(ownerName: "Latest", collections: [series], isLoading: true)
        root.onClose = { events.append("close") }
        root.onOpenVideo = { target in
            #expect(target.videoID == .bvid("BV12"))
            #expect(target.preview.title == video.title && target.preview.durationSeconds == 60)
            events.append(target.preview.ownerName)
        }
        #expect(navigation.topViewController === detail)
        detail.tableView(detail.tableView, didSelectRowAt: row)
        #expect(events == ["Latest"])
        root.tearDown()
        detail.tableView(detail.tableView, didSelectRowAt: row)
        #expect(events == ["Latest"])
    }

    @Test func lastRowPagesOnceAndFailedPageRetainsRowsAndCursor() async {
        var pages: [Int] = []
        let detail = UserSpaceCollectionsDetailController(collection: collection(), ownerName: "", fetch: { _, page in
            pages.append(page)
            if page == 1 { return ([archive(1), archive(1), archive(2)], 3) }
            if pages.count == 2 { throw URLError(.timedOut) }
            return ([archive(2), archive(3)], 3)
        }, openVideo: { _ in })
        detail.loadViewIfNeeded()
        detail.loadNextPage()
        await detail.loadTask?.value
        #expect(detail.archives.map(\.aid) == [1, 2])
        #expect(detail.tableView.numberOfRows(inSection: 0) == 2)
        func display(_ row: Int) {
            detail.tableView(detail.tableView, willDisplay: UITableViewCell(), forRowAt: IndexPath(row: row, section: 0))
        }
        display(0)
        #expect(detail.loadTask == nil)
        display(1)
        display(1)
        await detail.loadTask?.value
        #expect(pages == [1, 2])
        #expect(detail.archives.map(\.aid) == [1, 2])
        #expect(detail.contentUnavailableConfiguration == nil && detail.tableView.tableFooterView == nil)
        display(1)
        await detail.loadTask?.value
        #expect(detail.archives.map(\.aid) == [1, 2, 3])
        #expect(detail.tableView.numberOfRows(inSection: 0) == 3)
        display(2)
        #expect(detail.loadTask == nil && pages == [1, 2, 2])
    }

    @Test func retryRequestsFirstPageAgainAndEmptyResultStopsPaging() async throws {
        var pages: [Int] = []
        let detail = UserSpaceCollectionsDetailController(collection: collection(), ownerName: "", fetch: { _, page in
            pages.append(page)
            if pages.count == 1 { throw URLError(.notConnectedToInternet) }
            return ([], 3)
        }, openVideo: { _ in })
        detail.loadViewIfNeeded()
        await detail.loadTask?.value
        let failure = try #require(detail.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        let retry = try #require(failure.buttonProperties.primaryAction)
        UIButton().sendAction(retry)
        await detail.loadTask?.value
        let empty = try #require(detail.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        #expect(empty.text == String(localized: "No Videos"))
        #expect(empty.buttonProperties.primaryAction == nil && detail.navigationItem.rightBarButtonItem == nil)
        detail.loadNextPage()
        #expect(detail.loadTask == nil && pages == [1, 1])
    }

    @Test func cancelledRequestCannotPublishLateRows() async {
        weak var loading: UserSpaceCollectionsDetailController?
        let detail = UserSpaceCollectionsDetailController(collection: collection(), ownerName: "", fetch: { _, _ in
            // Simulate a transport that still returns data after the detail is popped.
            loading?.cancelLoading()
            return ([archive(1)], 1)
        }, openVideo: { _ in })
        loading = detail
        detail.loadViewIfNeeded()
        let task = detail.loadTask
        await task?.value
        #expect(task?.isCancelled == true)
        #expect(detail.archives.isEmpty && detail.navigationItem.rightBarButtonItem == nil)
    }

    @Test func queueFiltersInvalidTargetsAndKeepsCollectionIdentity() throws {
        let videos = [archive(1, bvid: "BV1"), archive(0), archive(2, bvid: " ")]
        #expect(videos[1].target(ownerName: "Owner") == nil)
        #expect(videos[2].target(ownerName: "Owner")?.videoID == .aid(2))
        #expect(collection().playbackQueue(archives: Array(videos.prefix(2)), ownerName: "Owner") == nil)
        let season = try #require(collection().playbackQueue(archives: videos, ownerName: "Owner"))
        #expect(season.kind == .ugcSeason(seasonId: 7))
        #expect(season.currentIndex == 0 && season.queueTitle == "Playlist")
        #expect(season.items.map(\.id) == ["collection:season:7:1", "collection:season:7:2"])
        #expect(season.items.map(\.artist) == ["Owner", "Owner"])
        let series = try #require(collection(.series).playbackQueue(archives: videos, ownerName: "Owner"))
        #expect(series.kind == .playlist(name: "Playlist"))
        #expect(series.items.first?.id == "collection:series:7:1")
    }

    @Test func archiveCellReuseClearsMetadataAndPressedAppearance() {
        let cell = UserSpaceCollectionsCell(style: .default, reuseIdentifier: UserSpaceCollectionsCell.archiveID)
        cell.configure(archive(1))
        #expect(cell.accessibilityLabel?.contains(FormatUtils.duration(60)) == true)
        cell.setHighlighted(true, animated: false)
        #expect(abs(cell.contentView.alpha - 0.6) < 0.001)
        cell.prepareForReuse()
        cell.configure(UserSpaceCollectionArchive(aid: 2, bvid: nil, title: "Next", pic: nil,
                                                  duration: 0, pubdate: 0, stat: nil))
        #expect(cell.accessibilityLabel == "Next" && cell.contentView.alpha == 1)
    }
}
