import Foundation
import ImageIO
import Observation

/// Public detail metadata, kept next to the media. Each download can be moved or deleted independently.
struct OfflineDetailSnapshot: Codable, Equatable, Sendable {
	var desc = ""
	var tags: [String] = []
	var pubdate: Int?
	var view: Int?
	var danmaku: Int?
	var episodes: [BatchDownloadEpisodeItem] = []

	static let fileName = "detail.json"
	static let coverName = "cover.image"
	static let avatarName = "avatar.image"

	fileprivate struct Record {
		let addedAt: Date
		var cover: URL?
		var avatar: URL?
		var loaded = false
		var snapshot: OfflineDetailSnapshot?
	}

	@MainActor
	@Observable
	fileprivate final class Cache {
		@ObservationIgnored var records: [URL: Record] = [:]
		var revision = 0

		func record(for item: DownloadedVideo, includeDetail: Bool) -> Record {
			_ = revision
			let folder = item.folderURL
			var record: Record
			if let cached = records[folder], cached.addedAt == item.addedAt {
				if cached.loaded || !includeDetail { return cached }
				record = cached
			} else {
				record = Record(addedAt: item.addedAt, cover: coverURL(in: folder), avatar: avatarURL(in: folder))
			}
			if includeDetail {
				record.snapshot = read(in: folder)
				record.loaded = true
			}
			if records.count >= 2048 { records.removeAll(keepingCapacity: true) }
			records[folder] = record
			return record
		}
	}

	@MainActor private static let cache = Cache()

	@MainActor static func load(for item: DownloadedVideo) -> Self? {
		cache.record(for: item, includeDetail: true).snapshot
	}

	@MainActor static func coverURL(for item: DownloadedVideo) -> URL? {
		cache.record(for: item, includeDetail: false).cover
	}

	@MainActor static func avatarURL(for item: DownloadedVideo) -> URL? {
		cache.record(for: item, includeDetail: false).avatar
	}

	@MainActor static func invalidate(_ folder: URL) {
		guard cache.records.removeValue(forKey: folder) != nil else { return }
		cache.revision &+= 1
	}

	static func coverURL(in folder: URL) -> URL? { existing(coverName, in: folder) }
	static func avatarURL(in folder: URL) -> URL? { existing(avatarName, in: folder) }

	private static func existing(_ name: String, in folder: URL) -> URL? {
		let url = folder.appendingPathComponent(name)
		guard let metadata = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
			  metadata.isRegularFile == true, (metadata.fileSize ?? 0) > 0 else { return nil }
		return url
	}

	static func read(in folder: URL) -> Self? {
		guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
		return try? JSONDecoder().decode(Self.self, from: data)
	}

	func save(in folder: URL) throws {
		try JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
	}
}

extension OfflineDetailSnapshot {
	/// Values are copied before a suspension point. A user can delete a download during a backfill.
	private struct Input: Sendable {
		let aid: Int
		let cid: Int
		let season: Int?
		let episode: Int?
		let bangumi: Bool
		let cover: String
		let avatar: String?
		let mid: Int?
	}

	@concurrent
	static func persist(manifest: DownloadManifest, in folder: URL, network: DownloadNetworkPolicy) async {
		let input = Input(aid: manifest.aid, cid: manifest.cid, season: manifest.seasonId, episode: manifest.epId,
						  bangumi: manifest.isBangumi == true || manifest.epId != nil,
						  cover: manifest.coverURL, avatar: manifest.ownerAvatarURL, mid: manifest.ownerMid)
		_ = await fill(input, in: folder, network: network)
	}

	@MainActor
	static func backfill(_ items: [DownloadedVideo]) async -> Int {
		let network = DownloadNetworkPolicy.current
		// Rebuild the hard-link index after an app restart, before fetching anything missing.
		let known = items.compactMap { item -> (Int, URL)? in
			guard item.modelContext != nil, !item.isDeleted,
				  DownloadStagingIdentity.isValidComponent(item.folderName),
				  let mid = item.ownerMid, mid > 0 else { return nil }
			return (mid, item.folderURL)
		}
		await OfflineAvatarLinks.shared.register(known)
		var count = 0
		for item in items {
			guard !Task.isCancelled, let path = PlayerViewModel.resolvedDownloadNetworkPath(),
				  path.admits(cellularEnabled: network.allowsCellular) else { break }
			guard item.modelContext != nil, !item.isDeleted,
				  DownloadStagingIdentity.isValidComponent(item.folderName) else { continue }
			let folder = item.folderURL
			let input = Input(aid: item.aid, cid: item.cid, season: item.seasonId, episode: item.epId,
							  bangumi: item.resolvedIsBangumi, cover: item.coverURL,
							  avatar: item.ownerAvatarURL, mid: item.ownerMid)
			if await fill(input, in: folder, network: network) {
				invalidate(folder)
				count += 1
			}
		}
		return count
	}

	@concurrent
	private static func fill(_ input: Input, in folder: URL, network: DownloadNetworkPolicy) async -> Bool {
		guard !Task.isCancelled, let attributes = try? FileManager.default.attributesOfItem(atPath: folder.path),
			  let inode = attributes[.systemFileNumber] as? NSNumber else { return false }
		let coverMissing = coverURL(in: folder) == nil
		let avatarMissing = avatarURL(in: folder) == nil
		let detailMissing = existing(fileName, in: folder) == nil
		guard detailMissing || coverMissing || (avatarMissing && input.avatar?.isEmpty == false) else { return false }
		let resolved = await resolve(input, loadDetails: detailMissing)
		guard !Task.isCancelled else { return false }
		let full = CGSize(width: 960, height: 540)
		async let image = fetchImage(coverMissing ? resolved.cover : nil, size: full, network: network)
		let small = CGSize(width: 144, height: 144)
		async let face = fetchImage(avatarMissing ? resolved.avatar : nil, size: small, network: network)
		let (coverData, avatarData) = await (image, face)
		guard !Task.isCancelled, let current = try? FileManager.default.attributesOfItem(atPath: folder.path),
			  (current[.systemFileNumber] as? NSNumber) == inode else { return false }
		var updated = false
		if let detail = resolved.detail, (try? detail.save(in: folder)) != nil { updated = true }
		let target = folder.appendingPathComponent(coverName)
		if let coverData, (try? coverData.write(to: target, options: .atomic)) != nil {
			updated = true
		}
		if let avatarData, await OfflineAvatarLinks.shared.store(avatarData, mid: resolved.mid, in: folder) {
			updated = true
		}
		return updated
	}

	private struct Resolved: Sendable {
		var detail: OfflineDetailSnapshot?
		var cover: String
		var avatar: String?
		var mid: Int?
	}

	private static func resolve(
		_ input: Input, loadDetails: Bool
	) async -> Resolved {
		var detail: Self?
		var cover = input.cover
		var avatar = input.avatar
		var mid = input.mid
		if loadDetails {
			if input.bangumi {
				if input.season != nil || input.episode != nil,
				   let season = try? await PGCAPI.getSeason(seasonId: input.season ?? 0,
															episodeId: input.season == nil ? input.episode : nil) {
					detail = Self(desc: season.evaluate ?? "", tags: season.styles ?? [],
								  view: season.stat?.views, danmaku: season.stat?.danmakus,
								  episodes: BatchDownloadSelectionState.items(from: season))
					if cover.isEmpty { cover = season.cover ?? "" }
				}
			} else if input.aid > 0, let info = try? await VideoAPI.getVideoInfo(id: .aid(input.aid)) {
				let tags = try? await VideoAPI.getTags(aid: input.aid, cid: input.cid)
				detail = Self(desc: info.desc == "-" ? "" : info.desc, tags: tags?.map(\.tagName) ?? [],
							  pubdate: info.pubdate, view: info.stat.view, danmaku: info.stat.danmaku,
							  episodes: BatchDownloadSelectionState.items(from: info))
				if cover.isEmpty { cover = info.pic }
				if avatar?.isEmpty != false { avatar = info.owner.face }
				if mid == nil { mid = info.owner.mid }
			}
		}
		return Resolved(detail: detail, cover: cover, avatar: avatar, mid: mid)
	}

	private static func fetchImage(_ raw: String?, size: CGSize, network: DownloadNetworkPolicy) async -> Data? {
		guard let raw, !raw.isEmpty, !Task.isCancelled,
			  let url = URL(string: raw.biliResized(toPixel: size)), url.scheme == "https",
			  let host = url.host?.lowercased(),
			  host.hasSuffix(".hdslb.com") || host.hasSuffix(".biliimg.com") else { return nil }
		var request = URLRequest(url: url, timeoutInterval: 6)
		network.apply(to: &request)
		request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
		guard let (data, response) = try? await URLSession.shared.data(for: request),
			  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
			  !data.isEmpty, data.count < 8 * 1024 * 1024,
			  let source = CGImageSourceCreateWithData(data as CFData, nil),
			  CGImageSourceGetCount(source) > 0 else { return nil }
		return data
	}
}

/// A shared avatar is a hard link in each video directory. Deleting the final directory frees the data.
actor OfflineAvatarLinks {
	static let shared = OfflineAvatarLinks()
	private var sources: [Int: Set<URL>] = [:]

	func register(_ entries: [(Int, URL)]) {
		for (mid, folder) in entries {
			let file = folder.appendingPathComponent(OfflineDetailSnapshot.avatarName)
			sources[mid, default: []].insert(file)
		}
	}

	func store(_ data: Data, mid: Int?, in folder: URL) -> Bool {
		let destination = folder.appendingPathComponent(OfflineDetailSnapshot.avatarName)
		guard let mid, mid > 0 else { return (try? data.write(to: destination, options: .atomic)) != nil }
		var linked = false
		for source in sources[mid] ?? [] where source != destination {
			guard let bytes = try? Data(contentsOf: source) else {
				sources[mid]?.remove(source)
				continue
			}
			guard bytes == data else { continue }
			linked = (try? FileManager.default.linkItem(at: source, to: destination)) != nil
			break
		}
		guard linked || (try? data.write(to: destination, options: .atomic)) != nil else { return false }
		register([(mid, folder)])
		if folder.deletingLastPathComponent().standardizedFileURL == DownloadStore.stagingDir.standardizedFileURL {
			// The download transaction moves this whole directory at commit time.
			let final = DownloadStore.downloadsDir.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
			register([(mid, final)])
		}
		return true
	}
}
