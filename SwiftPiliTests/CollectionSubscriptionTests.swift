import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("UGC collection subscription")
struct CollectionSubscriptionTests {
	private typealias State = VideoDetailPartsPageState
	private typealias Season = VideoInfo.UGCSeason

	private var season: Season {
		Season(id: 30, title: "Course", cover: nil, intro: nil, epCount: nil, sections: [
			.init(id: 1, title: "", episodes: [.init(id: 1, aid: 100, cid: 10, title: "Intro")]),
		])
	}

	@Test func relationDecodesBooleanAndNumericSeasonFlags() throws {
		let decoder = JSONDecoder()
		let boolean = try decoder.decode(ArchiveRelationResult.self, from: Data(#"{"season_fav":true,"like":false}"#.utf8))
		let numeric = try decoder.decode(ArchiveRelationResult.self, from: Data(#"{"season_fav":0}"#.utf8))
		let missing = try decoder.decode(ArchiveRelationResult.self, from: Data(#"{"attention":false}"#.utf8))
		#expect(boolean.seasonFav == true)
		#expect(numeric.seasonFav == false)
		#expect(missing.seasonFav == nil)
	}

	@Test func onlySeasonDrawersExposeASubscriptionTarget() throws {
		let collection = State(source: .season(season, currentAid: 100, currentCid: 10, owner: "Creator"), mode: .list)
		let target = try #require(collection.subscriptionTarget)
		#expect(target.seasonId == 30)
		#expect(target.aid == 100)

		let page = VideoInfo.VideoPage(cid: 10, page: 1, part: "P1", duration: 60, dimension: nil)
		#expect(State(source: .parts([page], currentCid: 10), mode: .list).subscriptionTarget == nil)
		let invalid = State(source: .season(season, currentAid: 0, currentCid: nil, owner: ""), mode: .list)
		#expect(invalid.subscriptionTarget == nil)
	}

	@Test func signedOutDrawerKeepsOnlyTheDisplayModeToggle() {
		guard !AuthManager.shared.isLoggedIn else { return }
		let page = VideoDetailPartsPageController()
		defer { page.tearDown() }
		page.update(source: .season(season, currentAid: 100, currentCid: 10, owner: "Creator"), mode: .list,
					onMode: { _ in }, onFinish: { _ in })
		page.loadViewIfNeeded()
		let identifiers = page.navigationItem.rightBarButtonItems?.compactMap(\.accessibilityIdentifier) ?? []
		#expect(identifiers == ["video.episodes.displayMode"])
	}

	@Test func signedOutStoreIgnoresRecordedState() {
		guard !AuthManager.shared.isLoggedIn else { return }
		let store = SeasonSubscriptionStore()
		store.record(seasonId: 30, subscribed: true)
		#expect(store.isSubscribed(30) == nil)
		#expect(!store.isPending(30))
	}
}
