import Foundation

enum DownloadsGroupKey: Hashable {
	case uploader(String), series(String), folder(String)
}

struct DownloadsCompletedRow: Equatable {
	enum Kind: Equatable {
		case video(DownloadFileSnapshot, parent: DownloadsGroupKey?)
		case group(DownloadsGroupKey, members: [DownloadFileSnapshot])
		case archive
	}

	let kind: Kind
	let title: String
	var subtitle: String?
	var cover: String?
	var avatar: String?
	var mid: Int?
	var duration = 0
	var resumeSeconds = 0
	var resumeEpisodeHint: String?
	var quality: String?
	var progress: Double?
	var bytes: Int64
	var missing = 0
	var expanded = false
	var selection: Bool?
	var canExport = false
	var endsGroup = false
	var isBangumiSeason = false
	/// Symbol shown in the compact group avatar slot instead of an initial.
	var groupSymbol: String?

	var isChild: Bool {
		if case .video(_, .some) = kind { return true }
		return false
	}

	var isGroup: Bool {
		if case .group = kind { return true }
		return false
	}

	var canPlayQueue: Bool {
		guard case .group(_, let members) = kind else { return false }
		return selection == nil && members.count > missing
	}

	var usesGrid: Bool {
		switch kind {
		case .video(_, nil): true
		case .group(.series, _): !expanded
		default: false
		}
	}
}

/// Keep SwiftData objects out of reusable cells and long-lived context menus.
@MainActor
struct DownloadsCompletedList {
	enum Empty: Equatable { case downloads, matches, uploaders, series }

	private(set) var rows: [DownloadsCompletedRow] = []
	private(set) var selectableIDs: [String] = []
	private(set) var empty: Empty?
	private(set) var groups: [DownloadsGroupKey: [DownloadedVideo]] = [:]
	private(set) var queueTitles: [DownloadsGroupKey: String] = [:]
	let completed: [DownloadedVideo]
	let playable: [DownloadedVideo]

	init(completed: [DownloadedVideo], mode: DownloadBrowseMode, sort: DownloadSortOption,
		 broken: Set<String>, selection: DownloadBatchSelectionState?, exporting: Bool,
		 uploaders: Set<String>, series: Set<String>, searching: Bool, hasActive: Bool, hasExports: Bool,
		 folderStore: DownloadFolderStore = DownloadFolderStore(), expandedFolders: Set<String> = []) {
		self.completed = completed
		playable = completed.filter { !broken.contains($0.id) }
		guard !completed.isEmpty else {
			if !hasActive {
				if searching { empty = .matches }
				else if !hasExports { empty = .downloads }
			}
			return
		}

		func video(_ item: DownloadedVideo, parent: DownloadsGroupKey? = nil,
				   episode: DownloadSeriesGroup? = nil) -> DownloadsCompletedRow {
			let missing = broken.contains(item.id)
			return DownloadsCompletedRow(
				kind: .video(item.fileSnapshot, parent: parent),
				title: episode.map { DownloadsView.episodeShortTitle(for: item, in: $0) } ?? item.title,
				subtitle: parent == nil && !item.ownerName.isEmpty ? item.ownerName : nil,
				// nil selects the compact (no artwork) layout. An absent file still needs a cover slot.
				cover: episode == nil ? (OfflineDetailSnapshot.coverURL(for: item)?.absoluteString ?? "") : nil,
				duration: item.durationSeconds,
				resumeSeconds: item.resumePositionSeconds,
				quality: item.qualityLabel, progress: item.watchedFraction, bytes: item.fileSizeBytes,
				missing: missing ? 1 : 0, selection: selection?.contains(item.id), canExport: !missing && !exporting
			)
		}

		switch mode {
		case .all:
			selectableIDs = completed.map(\.id)
			rows = completed.map { video($0) }
		case .byUploader:
			let result = DownloadsView.buildUploaderGroups(from: completed, sort: sort, brokenIDs: broken)
			if result.groups.isEmpty { empty = .uploaders }
			for group in result.groups {
				let key = DownloadsGroupKey.uploader(group.id)
				groups[key] = group.videos
				queueTitles[key] = group.ownerName
				let ids = group.videos.map(\.id)
				selectableIDs += ids
				let expanded = uploaders.contains(group.id)
				rows.append(.init(
					kind: .group(key, members: group.videos.map(\.fileSnapshot)), title: group.ownerName,
					subtitle: String(format: String(localized: "%lld videos"), ids.count),
					avatar: group.videos.lazy.compactMap { OfflineDetailSnapshot.avatarURL(for: $0) }.first?.absoluteString,
					mid: group.ownerMid, bytes: group.totalBytes,
					missing: group.brokenCount, expanded: expanded, selection: selection?.allSelected(in: ids)
				))
				if expanded {
					rows += group.videos.map { video($0, parent: key) }
					rows[rows.count - 1].endsGroup = true
				}
			}
			if !result.bangumiItems.isEmpty {
				rows.append(.init(kind: .archive, title: String(localized: "Bangumi & Shows"),
								  subtitle: String(format: String(localized: "%d episodes"), result.bangumiItems.count),
								  bytes: result.bangumiItems.reduce(0) { $0 + max(0, $1.fileSizeBytes) }))
			}
		case .series:
			let result = DownloadsView.buildSeriesGroups(from: completed, sort: sort, brokenIDs: broken)
			if result.isEmpty { empty = .series }
			for group in result {
				let key = DownloadsGroupKey.series(group.id)
				groups[key] = group.episodes
				queueTitles[key] = group.title
				let ids = group.episodes.map(\.id)
				selectableIDs += ids
				let expanded = series.contains(group.id)
				let count = String(format: String(localized: "%d episodes"), ids.count)
				let subtitle = group.subtitle ?? (group.isBangumiSeason ? String(localized: "Bangumi") : nil)
				let resumeHint = Self.resumeEpisodeHint(for: group, broken: broken)
				rows.append(.init(
					kind: .group(key, members: group.episodes.map(\.fileSnapshot)), title: group.title,
					subtitle: [subtitle, count, resumeHint].compactMap { $0 }.joined(separator: "  "),
					cover: group.episodes.lazy.compactMap { OfflineDetailSnapshot.coverURL(for: $0) }.first?.absoluteString ?? "",
					resumeEpisodeHint: resumeHint, bytes: group.totalBytes, missing: group.brokenCount,
					expanded: expanded, selection: selection?.allSelected(in: ids), isBangumiSeason: group.isBangumiSeason
				))
				if expanded {
					rows += group.episodes.map { video($0, parent: key, episode: group) }
					rows[rows.count - 1].endsGroup = true
				}
			}
		case .folders:
			let result = DownloadsView.buildFolderGroups(
				from: completed, sort: sort, brokenIDs: broken,
				store: folderStore, includeEmptyFolders: !searching
			)
			for group in result {
				let key = DownloadsGroupKey.folder(group.id)
				groups[key] = group.videos
				queueTitles[key] = group.title
				let ids = group.videos.map(\.id)
				selectableIDs += ids
				let expanded = expandedFolders.contains(group.id)
				rows.append(.init(
					kind: .group(key, members: group.videos.map(\.fileSnapshot)), title: group.title,
					subtitle: String(format: String(localized: "%lld videos"), ids.count),
					bytes: group.totalBytes, missing: group.brokenCount,
					expanded: expanded, selection: selection?.allSelected(in: ids),
					groupSymbol: group.isUncategorized ? "tray" : "folder.fill"
				))
				if expanded, !group.videos.isEmpty {
					rows += group.videos.map { video($0, parent: key) }
					rows[rows.count - 1].endsGroup = true
				}
			}
		}
	}

	private static func resumeEpisodeHint(for group: DownloadSeriesGroup, broken: Set<String>) -> String? {
		let valid = group.episodes.filter { !broken.contains($0.id) }
		guard !valid.isEmpty else { return nil }
		if let inProgress = valid.last(where: { $0.resumePositionSeconds > 0 && ($0.watchedFraction ?? 0) < 0.95 }) {
			let index = (group.episodes.firstIndex(where: { $0.id == inProgress.id }) ?? 0) + 1
			let part = inProgress.partIndex ?? index
			return String(format: String(localized: "Resume P%d"), part)
		}
		if let lastFinishedIndex = valid.lastIndex(where: { ($0.watchedFraction ?? 0) >= 0.95 }),
		   lastFinishedIndex + 1 < valid.count {
			let nextEpisode = valid[lastFinishedIndex + 1]
			let index = (group.episodes.firstIndex(where: { $0.id == nextEpisode.id }) ?? 0) + 1
			let part = nextEpisode.partIndex ?? index
			return String(format: String(localized: "Next P%d"), part)
		}
		return nil
	}

	/// An expanded group and its children get full rows, so even long queues remain virtualized.
	static func lines(_ rows: [DownloadsCompletedRow], columns: Int) -> [[DownloadsCompletedRow]] {
		var result: [[DownloadsCompletedRow]] = []
		for row in rows {
			if row.usesGrid, let last = result.last, last.count < columns, last.first?.usesGrid == true {
				result[result.count - 1].append(row)
			} else {
				result.append([row])
			}
		}
		return result
	}
}

struct DownloadsDeletion {
	enum Scope: Equatable { case missing, selected, watched, group(DownloadsGroupKey) }
	let scope: Scope
	let files: [DownloadFileSnapshot]
	let title: String
	let action: String

	@MainActor
	func targets(in current: [DownloadedVideo], broken: Set<String>, locked: (String) -> Bool) -> [DownloadedVideo] {
		let confirmed = Set(files)
		return current.filter {
			confirmed.contains($0.fileSnapshot) && (scope != .missing || broken.contains($0.id)) && !locked($0.id)
		}
	}
}
