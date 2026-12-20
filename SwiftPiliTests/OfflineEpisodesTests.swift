import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Offline episode directory")
struct OfflineEpisodesTests {
	private var items: [UIKitVideoEpisodeItem] {
		(1...8).map { index in
			UIKitVideoEpisodeItem(
				id: "id-\(index)", isCurrent: index == 3,
				kind: .part(badge: "P\(index)", title: "Part \(index)", subtitle: "Part \(index)",
							showsGridSubtitle: true, durationText: nil),
				offlineAction: index.isMultiple(of: 2) ? .download : nil
			)
		}
	}

	@Test func oldBangumiDownloadsMatchOnBothMediaIdentifiers() {
		let local = DownloadedVideo(aid: 7, bvid: "ep123", cid: 55, title: "Episode 2",
									coverURL: "", ownerName: "Season", durationSeconds: 60,
									qualityCode: 80, qualityLabel: "1080P", codecs: "",
									folderName: "test", hasSeparateAudio: false, fileSizeBytes: 5)
		func episode(_ aid: Int, _ cid: Int) -> BatchDownloadEpisodeItem {
			BatchDownloadEpisodeItem(aid: aid, bvid: "BV1test", cid: cid, epId: 123,
									 indexLabel: "2", title: "Episode 2", durationSeconds: 60,
									 coverURL: "", ownerName: "Season", isBangumi: true)
		}
		#expect(OfflineEpisodes.matches(episode(7, 55), local))
		#expect(!OfflineEpisodes.matches(episode(7, 56), local))
		#expect(!OfflineEpisodes.matches(episode(8, 55), local))
	}

	@Test func directoryRetainsUnavailableEpisodesAndOriginalNumbers() throws {
		var state = VideoDetailPartsPageState(source: .offline(title: "Parts", episodes: items), mode: .grid)
		let full = state.snapshot(regular: false)
		#expect(full.rows.count == 8)
		#expect(full.activeID == "id-3")
		#expect(full.rows.filter { $0.item.offlineAction == .download }.count == 4)
		state.search(" P6 ")
		let filtered = state.snapshot(regular: true)
		#expect(filtered.rows.count == 1 && filtered.columns == 3)
		let row = try #require(filtered.rows.first)
		#expect(row.item == items[5])
		guard case .offline(let id) = row.selection else { Issue.record("Expected a download ID"); return }
		#expect(id == "id-6")
	}

	@Test func tappingMissingEpisodeDoesNotFinishOnlineSelectionAndSearchSurvivesDownload() throws {
		let page = VideoDetailPartsPageController()
		var selected: [String] = []
		page.onOfflineSelection = { selected.append($0) }
		func render(_ episodes: [UIKitVideoEpisodeItem]) {
			page.update(source: .offline(title: "Parts", episodes: episodes), mode: .list,
						onMode: { _ in }, onFinish: { _ in Issue.record("Unexpected automatic dismissal") })
		}
		var episodes = items
		render(episodes)
		page.loadViewIfNeeded()
		let child = try #require(page.children.first as? VideoEpisodeCollectionViewController)
		let grid = try #require(child.view.subviews.compactMap { $0 as? UICollectionView }.first)
		let search = try #require(page.navigationItem.searchController)
		search.searchBar.text = "P4"
		page.updateSearchResults(for: search)
		let path = IndexPath(item: 0, section: 0)
		child.collectionView(grid, didSelectItemAt: path)
		#expect(selected == ["id-4"])
		episodes[3].offlineAction = .downloading
		render(episodes)
		#expect(search.searchBar.text == "P4" && grid.numberOfItems(inSection: 0) == 1)
		page.tearDown()
		child.collectionView(grid, didSelectItemAt: path)
		#expect(selected == ["id-4"])
	}
}
