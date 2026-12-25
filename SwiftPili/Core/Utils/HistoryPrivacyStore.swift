import Foundation
import Observation

enum HistoryItemKind: String, CaseIterable, Identifiable, Hashable, Sendable {
	case all = ""
	case video = "archive"
	case bangumi = "pgc"
	case live = "live"
	case article = "article"

	var id: String { rawValue }

	var label: String {
		switch self {
		case .all: String(localized: "All")
		case .video: String(localized: "Videos")
		case .bangumi: String(localized: "Anime")
		case .live: String(localized: "Live")
		case .article: String(localized: "Articles")
		}
	}

	static func from(business: String) -> HistoryItemKind {
		switch business.lowercased() {
		case "pgc": return .bangumi
		case "live": return .live
		case "article", "article-list": return .article
		default: return .video
		}
	}
}

extension HistoryResult.HistoryItem {
	/// Identity of the destination, for collapsing repeat visits to the same
	/// content: a video ignores which part (cid) was watched, a bangumi season
	/// ignores which episode (epid), live is per room, articles per cvid.
	var dedupKey: String {
		switch kind {
		case .bangumi:
			if let season = HistoryItemRouting.bangumiSeasonID(for: self) { return "bangumi:\(season)" }
		case .live:
			let room = history?.oid ?? kid
			if room > 0 { return "live:\(room)" }
		case .article:
			if let cvid = HistoryItemRouting.articleID(for: self), cvid > 0 { return "article:\(cvid)" }
		case .all, .video:
			let aid = history?.oid ?? kid
			if aid > 0 { return "video:av\(aid)" }
			if let bvid { return "video:\(bvid)" }
		}
		return "item:\(id)"
	}

	/// Alias keys: the same episode reached as a UGC collection (archive,
	/// keyed by aid) and as bangumi (pgc, keyed by season) must collapse.
	/// A pgc row therefore also claims its episode aid, bridging both.
	var dedupKeys: Set<String> {
		var keys: Set<String> = [dedupKey]
		if kind == .bangumi, let oid = history?.oid, oid > 0 {
			keys.insert("video:av\(oid)")
		}
		return keys
	}

	/// Collapses alias-connected entries, keeping only the most recently
	/// played entry of each group (its destination and progress win).
	static func deduplicated(
		_ items: [HistoryResult.HistoryItem],
		extraKeys: [Int: Set<String>] = [:]
	) -> [HistoryResult.HistoryItem] {
		// Union-find over alias keys.
		var parent: [Int: Int] = [:]
		func find(_ x: Int) -> Int {
			var root = x
			while let p = parent[root], p != root { root = p }
			var node = x
			while let p = parent[node], p != root { parent[node] = root; node = p }
			return root
		}
		for i in items.indices { parent[i] = i }
		var owner: [String: Int] = [:]
		for (i, item) in items.enumerated() {
			for key in item.dedupKeys.union(extraKeys[i] ?? []) {
				if let other = owner[key] {
					let a = find(i), b = find(other)
					if a != b { parent[a] = b }
				} else {
					owner[key] = i
				}
			}
		}
		var best: [Int: Int] = [:]
		for i in items.indices {
			let root = find(i)
			if let current = best[root] {
				if items[i].viewAt > items[current].viewAt { best[root] = i }
			} else {
				best[root] = i
			}
		}
		let kept = Set(best.values)
		return items.enumerated().compactMap { kept.contains($0.offset) ? $0.element : nil }
	}
	/// Bangumi-only merge: archive rows of copyright bangumi episodes have
	/// no season key in the history payload, so each episode shows as its
	/// own row next to the pgc row. Resolve each archive row's
	/// redirect_url (cached) to a bangumi season key and collapse the
	/// group to the most recently played entry. UGC collections are
	/// deliberately not merged.
	static func deduplicatedResolvingBangumi(
		_ items: [HistoryResult.HistoryItem]
	) async -> [HistoryResult.HistoryItem] {
		var extraKeys: [Int: Set<String>] = [:]
		await withTaskGroup(of: (Int, Int?).self) { group in
			for (i, item) in items.enumerated() where item.kind == .video {
				let aid = item.history?.oid ?? item.kid
				guard aid > 0 else { continue }
				group.addTask {
					(i, await BangumiRedirectResolver.shared.seasonId(forAid: aid))
				}
			}
			for await (i, season) in group {
				if let season { extraKeys[i] = ["bangumi:\(season)"] }
			}
		}
		return deduplicated(items, extraKeys: extraKeys)
	}
}

enum HistoryItemRouting {
	enum Destination: Equatable, Sendable {
		case video(VideoRouteTarget)
		case bangumi(seasonId: Int, episodeId: Int?)
		case liveRoom(Int)
		case article(Int)
	}

	static func coverSources(for item: HistoryResult.HistoryItem) -> VideoCoverSources {
		item.kind == .video ? VideoCoverSources(widescreen: item.coverURL) : .singleUnclassified(item.coverURL)
	}

	static func articleID(for item: HistoryResult.HistoryItem) -> Int? {
		item.historyBusiness == "article-list" ? item.history?.cid : (item.history?.oid ?? item.kid)
	}

	static func bangumiSeasonID(for item: HistoryResult.HistoryItem) -> Int? {
		if let uri = item.uri, let url = URL(string: uri),
		   case .bangumiDetail(let seasonID, _) = BiliURLParser.parse(url), seasonID > 0 {
			return seasonID
		}
		// PGC rows store the season in kid and the episode's archive in history.oid.
		return item.kid > 0 ? item.kid : nil
	}

	static func destination(for item: HistoryResult.HistoryItem) -> Destination? {
		switch item.kind {
		case .bangumi:
			guard let seasonId = bangumiSeasonID(for: item) else { return nil }
			let episodeId = item.history?.epid.flatMap { $0 > 0 ? $0 : nil }
			return .bangumi(seasonId: seasonId, episodeId: episodeId)

		case .live:
			let roomId = item.history?.oid ?? item.kid
			guard roomId > 0 else { return nil }
			return .liveRoom(roomId)

		case .article:
			guard let cvid = articleID(for: item), cvid > 0 else { return nil }
			return .article(cvid)

		case .all, .video:
			guard let target = VideoRouteTarget.make(
				bvid: item.bvid,
				aid: item.history?.oid ?? item.kid,
				title: item.title,
				coverURL: item.coverURL,
				ownerName: item.authorName,
				durationSeconds: item.duration
			) else { return nil }
			return .video(target)
		}
	}

	@MainActor
	static func open(
		_ item: HistoryResult.HistoryItem,
		in coordinator: AppCoordinator,
		account: BlocklistManager.AccountSource?,
		zoom: RouteZoomSource = .none
	) {
		guard let account, account == BlocklistManager.AccountSource.capture(),
			  let destination = destination(for: item) else { return }
		switch destination {
		case .video(let target):
			// Copyright bangumi archives opened as UGC have no episode list
			// and fail playback; resolve redirect_url first (cached) and
			// reroute to the bangumi season/episode when present.
			let aid = item.history?.oid ?? item.kid
			guard aid > 0 else {
				coordinator.navigateToVideo(zoom.id.map(target.opening(from:)) ?? target)
				return
			}
			Task { @MainActor in
				let redirect = await BangumiRedirectResolver.shared.redirect(forAid: aid)
				guard account == BlocklistManager.AccountSource.capture() else { return }
				if let redirect, let seasonId = redirect.seasonId {
					if let episodeId = redirect.episodeId {
						let episode = BangumiHistoryEpisode(
							id: episodeId, aid: item.history?.oid, cid: item.history?.cid,
							progress: item.progress, duration: item.duration, account: account
						)
						coordinator.navigate(to: .bangumiHistory(seasonId, episode: episode, zoom: zoom))
					} else {
						coordinator.navigate(to: .bangumiDetail(seasonId, zoom: zoom))
					}
				} else {
					coordinator.navigateToVideo(zoom.id.map(target.opening(from:)) ?? target)
				}
			}
		case .bangumi(let seasonId, let episodeId):
			if let episodeId {
				let episode = BangumiHistoryEpisode(
					id: episodeId, aid: item.history?.oid, cid: item.history?.cid,
					progress: item.progress, duration: item.duration, account: account
				)
				coordinator.navigate(to: .bangumiHistory(seasonId, episode: episode, zoom: zoom))
			} else {
				_ = BangumiEpisodeJumpRequest.shared.consumePreferredEpisodeId(forSeasonId: seasonId)
				coordinator.navigate(to: .bangumiDetail(seasonId, zoom: zoom))
			}
		case .liveRoom(let roomId):
			coordinator.navigate(to: .liveRoom(roomId, zoom: zoom))
		case .article(let cvid):
			coordinator.navigate(to: .articleReader(cvid))
		}
	}

	static func shareURL(for item: HistoryResult.HistoryItem) -> URL? {
		switch item.kind {
		case .bangumi:
			if let epid = item.history?.epid, epid > 0 {
				return URL(string: "https://www.bilibili.com/bangumi/play/ep\(epid)")
			}
			guard let sid = bangumiSeasonID(for: item) else { return nil }
			return URL(string: "https://www.bilibili.com/bangumi/play/ss\(sid)")
		case .live:
			let roomId = item.history?.oid ?? item.kid
			return roomId > 0 ? URL(string: "https://live.bilibili.com/\(roomId)") : nil
		case .article:
			guard let cvid = articleID(for: item), cvid > 0 else { return nil }
			return URL(string: "https://www.bilibili.com/read/cv\(cvid)")
		case .all, .video:
			if let bvid = item.bvid {
				return URL(string: "https://www.bilibili.com/video/\(bvid)")
			}
			let aid = item.history?.oid ?? item.kid
			return aid > 0 ? URL(string: "https://www.bilibili.com/video/av\(aid)") : nil
		}
	}
}

@MainActor
@Observable
final class HistoryPrivacyStore {
	nonisolated static let defaultsKey = "history_recording_paused"
	static let shared = HistoryPrivacyStore()

	private(set) var isPaused: Bool
	private(set) var isUpdating = false

	private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		self.isPaused = defaults.bool(forKey: Self.defaultsKey)
	}

	nonisolated static var isRecordingPausedLocally: Bool {
		UserDefaults.standard.bool(forKey: defaultsKey)
	}

	func applyLocalState(_ paused: Bool) {
		isPaused = paused
		defaults.set(paused, forKey: Self.defaultsKey)
	}

	func syncFromCloud() async {
		guard AuthManager.shared.isLoggedIn else { return }
		do {
			let cloudPaused = try await UserAPI.getHistoryPaused()
			applyLocalState(cloudPaused)
		} catch {
			PlayerLog.log("[HistoryPrivacy] cloud sync failed: \(error)")
		}
	}

	@discardableResult
	func setPaused(_ paused: Bool) async -> Bool {
		guard !isUpdating else { return false }
		let previous = isPaused
		applyLocalState(paused)

		guard AuthManager.shared.isLoggedIn else {
			return true
		}

		isUpdating = true
		defer { isUpdating = false }
		do {
			try await UserAPI.setHistoryPaused(paused)
			return true
		} catch {
			applyLocalState(previous)
			PlayerLog.log("[HistoryPrivacy] setPaused(\(paused)) failed: \(error)")
			AppNoticeCenter.shared.showError(error.localizedDescription)
			return false
		}
	}
}

/// Resolves an archive aid to its bangumi redirect (season/episode) via
/// the view API's redirect_url, completing an episode-only redirect to a
/// season through the PGC season API. Positive results persist across
/// launches; negatives are cached for the session only.
actor BangumiRedirectResolver {
	static let shared = BangumiRedirectResolver()

	private var cache: [Int: BangumiRedirect?] = [:]
	private var inFlight: [Int: Task<BangumiRedirect?, Never>] = [:]
	private let defaultsKey = "bangumi_redirect_season_by_aid"

	init() {
		if let stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] {
			for (key, value) in stored {
				let parts = value.split(separator: ":").map { Int($0) }
				if let aid = Int(key), let season = parts.first ?? nil, season > 0 {
					let episode = parts.count > 1 ? parts[1] : nil
					cache[aid] = BangumiRedirect(seasonId: season, episodeId: episode)
				}
			}
		}
	}

	func seasonId(forAid aid: Int) async -> Int? {
		await redirect(forAid: aid)?.seasonId
	}

	func redirect(forAid aid: Int) async -> BangumiRedirect? {
		if let cached = cache[aid] { return cached }
		if let task = inFlight[aid] { return await task.value }
		let task = Task<BangumiRedirect?, Never> {
			guard let info = try? await VideoAPI.getVideoInfo(id: .aid(aid)),
				  var redirect = info.bangumiRedirect else { return nil }
			if redirect.seasonId == nil, let episodeId = redirect.episodeId,
			   let season = try? await PGCAPI.getSeason(seasonId: 0, episodeId: episodeId),
			   let seasonId = season.seasonId, seasonId > 0 {
				redirect = BangumiRedirect(seasonId: seasonId, episodeId: episodeId)
			}
			return redirect
		}
		inFlight[aid] = task
		let result = await task.value
		inFlight[aid] = nil
		cache[aid] = result
		if let season = result?.seasonId {
			var stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
			stored[String(aid)] = result?.episodeId.map { "\(season):\($0)" } ?? String(season)
			UserDefaults.standard.set(stored, forKey: defaultsKey)
		}
		return result
	}
}
