import Foundation
import Observation

/// Explicit source changes carry subsecond positions, including zero and the final seconds.
struct OfflinePlaybackPoint: Equatable, Sendable {
	let position: TimeInterval
	let playing: Bool
	var onlineFailed = false

	init(position: TimeInterval, playing: Bool) {
		self.position = position.isFinite ? max(0, position) : 0
		self.playing = playing
	}

	@MainActor init(player: PlayerViewModel) {
		self.init(position: player.pendingSeekTarget ?? player.resumeAtTime ?? player.mediaTime,
				  playing: player.playbackIntent == .playing && !player.playbackEnded)
	}

	static var failureMessage: String {
		String(localized: "Online playback unavailable. Continuing offline.")
	}
}

/// Scoped to one navigation stack. Capture the online clock before the departing
/// route pauses its owner or tears down its backend.
@MainActor
final class OfflinePlaybackHandoff {
	@MainActor
	final class Trip {
		let downloadID: String
		let aid: Int
		let cid: Int
		let episodeID: Int?
		let point: OfflinePlaybackPoint
		let origin: PlayerRouteDestination
		let destination: PlayerRouteDestination
		private weak var coordinator: AppCoordinator?
		fileprivate var started = false
		fileprivate var failed = false

		init(downloadID: String, aid: Int, cid: Int, episodeID: Int?, point: OfflinePlaybackPoint,
			 origin: PlayerRouteDestination, destination: PlayerRouteDestination, coordinator: AppCoordinator) {
			self.downloadID = downloadID
			self.aid = aid
			self.cid = cid
			self.episodeID = episodeID
			self.point = point
			self.origin = origin
			self.destination = destination
			self.coordinator = coordinator
		}

		func matches(aid: Int?, cid: Int?, source: PlayerViewModel.StreamSource) -> Bool {
			guard self.cid == cid, (self.aid <= 0 || self.aid == aid) else { return false }
			switch (destination.route, source) {
			case (.video, .ugc): return true
			case (.bangumi, .pgc(let id)): return episodeID == nil || episodeID == id
			default: return false
			}
		}

		func returnPoint(aid: Int?, cid: Int?, source: PlayerViewModel.StreamSource,
						 online: OfflinePlaybackPoint) -> OfflinePlaybackPoint {
			matches(aid: aid, cid: cid, source: source) ? online : point
		}

		func fail() {
			guard let coordinator, coordinator.offlineHandoff.trip === self,
				  coordinator.activePlayerDestination == destination else { return }
			failed = true
			coordinator.goBack()
		}

		// Opening the URL is asynchronous. Stop monitoring once the first frame
		// arrives or the user changes episodes, routes or owners.
		func watchOpening(player: PlayerViewModel, lease: PlayerOwnerLease) {
			guard coordinator?.offlineHandoff.trip === self, player.isCurrentOwner(lease),
				  player.mode == .vod, !player.hasRenderedFirstFrame,
				  matches(aid: player.currentAid, cid: player.currentCid, source: player.currentSource)
			else { return }
			let failed = withObservationTracking {
				!player.hasRenderedFirstFrame && (
					player.error != nil || player.unavailability != nil || player.terminalOpenFailure
						|| (player.isBuffering && player.streamRecoveryOwnsWork)
				)
			} onChange: { [weak self, weak player] in
				Task { @MainActor in
					guard let player else { return }
					self?.watchOpening(player: player, lease: lease)
				}
			}
			if failed { fail() }
		}
	}

	private var trip: Trip?
	private var pendingReturn: (downloadID: String, point: OfflinePlaybackPoint)?

	func begin(_ trip: Trip) {
		pendingReturn = nil
		self.trip = trip
	}

	func takeStart(for route: PlayerScreenRoute, position: PlayerRoutePosition?) -> Trip? {
		guard let trip, !trip.started, trip.destination.route == route,
			  trip.destination.position == position else { return nil }
		trip.started = true
		return trip
	}

	func routeWillChange(from previous: PlayerRouteDestination?, to next: PlayerRouteDestination?,
						 player: PlayerViewModel?) {
		pendingReturn = nil
		guard let trip else { return }
		self.trip = nil
		guard previous == trip.destination, next == trip.origin else { return }
		var point = trip.point
		if trip.failed {
			point.onlineFailed = true
		} else if let player, player.mode == .vod, player.currentURL != nil {
			point = trip.returnPoint(aid: player.currentAid, cid: player.currentCid,
									 source: player.currentSource, online: .init(player: player))
		}
		pendingReturn = (trip.downloadID, point)
	}

	func consumeReturn(downloadID: String) -> OfflinePlaybackPoint? {
		defer { pendingReturn = nil }
		guard pendingReturn?.downloadID == downloadID else { return nil }
		return pendingReturn?.point
	}
}
