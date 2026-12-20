import Foundation
import Testing
@testable import SwiftPili

@MainActor
@Suite("Switching between a download and its online detail page")
struct OfflinePlaybackHandoffTests {
	private func open(_ coordinator: AppCoordinator, bangumi: Bool = false, episodeID: Int? = nil) throws
		-> OfflinePlaybackHandoff.Trip {
		coordinator.navigate(to: .offlinePlayer("part-two"))
		let origin = try #require(coordinator.activePlayerDestination)
		if bangumi {
			coordinator.navigate(to: .bangumiDetail(45, zoom: .none))
		} else {
			coordinator.navigate(to: .videoDetail(VideoRouteTarget(videoID: .aid(70))))
		}
		let destination = try #require(coordinator.activePlayerDestination)
		let trip = OfflinePlaybackHandoff.Trip(
			downloadID: "part-two", aid: 70, cid: 802, episodeID: episodeID,
			point: .init(position: 1.25, playing: false),
			origin: origin, destination: destination, coordinator: coordinator
		)
		coordinator.offlineHandoff.begin(trip)
		return trip
	}

	@Test func onlyTheRequestedRouteCanTakeTheInitialPositionOnce() throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator)
		let handoff = coordinator.offlineHandoff
		let route = trip.destination.route
		#expect(handoff.takeStart(for: route, position: trip.origin.position) == nil)
		#expect(handoff.takeStart(for: .video(.aid(71)), position: trip.destination.position) == nil)
		let start = try #require(handoff.takeStart(for: route, position: trip.destination.position))
		#expect(start.cid == 802)
		#expect(start.point == OfflinePlaybackPoint(position: 1.25, playing: false))
		#expect(handoff.takeStart(for: route, position: trip.destination.position) == nil)
	}

	@Test(arguments: [0.0, 1.5, 38.75, 599.95])
	func samePartUsesTheOnlineClockAndIntent(position: Double) throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator)
		let online = OfflinePlaybackPoint(position: position, playing: true)
		#expect(trip.returnPoint(aid: 70, cid: 802, source: .ugc, online: online) == online)
		#expect(trip.returnPoint(aid: 70, cid: 801, source: .ugc, online: online) == trip.point)
		#expect(trip.returnPoint(aid: 71, cid: 802, source: .ugc, online: online) == trip.point)
		#expect(trip.returnPoint(aid: 70, cid: 802, source: .pgc(epId: 8), online: online) == trip.point)
	}

	@Test func bangumiKeepsExactEpisodeAndSupportsOlderDownloadsWithoutEpisodeID() throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator, bangumi: true, episodeID: 8)
		#expect(trip.matches(aid: 70, cid: 802, source: .pgc(epId: 8)))
		#expect(!trip.matches(aid: 70, cid: 802, source: .pgc(epId: 9)))
		#expect(!trip.matches(aid: 70, cid: 801, source: .pgc(epId: 8)))
		let legacy = try open(AppCoordinator(playbackHookProvider: { nil }), bangumi: true)
		#expect(legacy.matches(aid: 70, cid: 802, source: .pgc(epId: 8)))
		#expect(!legacy.matches(aid: 70, cid: 801, source: .pgc(epId: 8)))
	}

	@Test(arguments: [true, false])
	func failedOpenRestoresPausedDownloadAndRequestsOneNotice(bangumi: Bool) throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator, bangumi: bangumi)
		trip.fail()
		#expect(coordinator.activePlayerDestination == trip.origin)
		let restored = try #require(coordinator.offlineHandoff.consumeReturn(downloadID: trip.downloadID))
		#expect(restored.onlineFailed)
		#expect(restored.position == trip.point.position)
		#expect(!restored.playing)
		#expect(coordinator.offlineHandoff.consumeReturn(downloadID: trip.downloadID) == nil)
		trip.fail()
		#expect(coordinator.activePlayerDestination == trip.origin)
	}

	@Test func backBeforeOpeningHasNoFailureAndDoesNotLeakAcrossDownloads() throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator)
		coordinator.goBack()
		#expect(coordinator.offlineHandoff.consumeReturn(downloadID: "other") == nil)
		#expect(coordinator.offlineHandoff.consumeReturn(downloadID: trip.downloadID) == nil)
	}

	@Test func staleFailureCannotPopAnotherRoute() throws {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let trip = try open(coordinator)
		coordinator.navigate(to: .userSpace(4))
		trip.fail()
		#expect(coordinator.stack(for: .home).last == .userSpace(4))
		coordinator.goBack()
		coordinator.goBack()
		#expect(coordinator.offlineHandoff.consumeReturn(downloadID: trip.downloadID) == nil)
	}
}
