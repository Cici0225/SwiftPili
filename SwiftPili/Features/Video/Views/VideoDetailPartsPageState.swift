import Foundation

struct VideoDetailPartsPageState {
	typealias Season = VideoInfo.UGCSeason

	enum Source {
		case parts([VideoInfo.VideoPage], currentCid: Int)
		case season(Season, currentAid: Int, currentCid: Int?, owner: String)
		case offline(title: String, episodes: [UIKitVideoEpisodeItem])
	}

	enum Selection {
		case part(VideoInfo.VideoPage)
		case episode(Season.Episode)
		case offline(String)
	}

	struct Row {
		let item: UIKitVideoEpisodeItem
		let selection: Selection
	}

	struct Snapshot {
		let rows: [Row]
		let columns: Int
		let activeID: String?
		let contextKey: String
	}

	private let source: Source
	let title: String
	let sections: [Season.Section]
	private(set) var sectionID: Int?
	private(set) var query = ""
	var mode: VideoEpisodeDrawerDisplayMode

	init(source: Source, mode: VideoEpisodeDrawerDisplayMode, previous: Self? = nil) {
		self.source = source
		self.mode = mode
		switch source {
		case let .offline(name, _):
			title = name
			sections = []
			if let previous, case .offline = previous.source { query = previous.query }
		case .parts:
			title = String(localized: "Parts")
			sections = []
			if let previous, case .parts = previous.source { query = previous.query }
		case let .season(season, aid, cid, _):
			title = season.title.isEmpty ? String(localized: "Collection") : season.title
			let available = (season.sections ?? []).filter { $0.episodes?.isEmpty == false }
			sections = available
			if let previous, case .season(let old, _, _, _) = previous.source, old.id == season.id,
			   let selected = previous.sectionID, available.contains(where: { $0.id == selected }) {
				sectionID = selected
				query = previous.query
			} else {
				let exact = available.first { section in
					section.episodes?.contains { $0.aid == aid && (cid == nil || $0.cid == cid) } == true
				}
				let fallback = available.first { section in section.episodes?.contains { $0.aid == aid } == true }
				sectionID = (exact ?? fallback ?? available.first)?.id
			}
		}
		if !canSearch { query = "" }
	}

	private var episodes: [Season.Episode] {
		sections.first { $0.id == sectionID }?.episodes ?? []
	}

	var subscriptionTarget: (seasonId: Int, aid: Int)? {
		guard case let .season(season, aid, _, _) = source, season.id > 0, aid > 0 else { return nil }
		return (season.id, aid)
	}

	var canSearch: Bool {
		switch source {
		case .offline(_, let items): items.count >= 8
		case .parts(let pages, _): pages.count >= 8
		case .season: episodes.count >= 8
		}
	}

	mutating func selectSection(_ id: Int) {
		guard sections.contains(where: { $0.id == id }) else { return }
		sectionID = id
		if !canSearch { query = "" }
	}

	mutating func search(_ text: String) {
		query = canSearch ? text : ""
	}

	func snapshot(regular: Bool) -> Snapshot {
		switch source {
		case let .offline(_, items):
			let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
			let rows = items.compactMap { item -> Row? in
				let badge: String
				let title: String
				switch item.kind {
				case .part(let index, let name, _, _, _), .seasonEpisode(let index, let name, _, _, _):
					badge = index
					title = name
				}
				guard term.isEmpty || badge.localizedStandardContains(term)
					|| title.localizedStandardContains(term) else { return nil }
				return Row(item: item, selection: .offline(item.id))
			}
			return Snapshot(rows: rows, columns: regular ? 3 : 2,
							activeID: items.first(where: \.isCurrent)?.id,
							contextKey: "offline-\(mode.rawValue)-\(term.isEmpty)")
		case let .parts(pages, currentCid):
			// Filtering must not change the grid density or the displayed part numbers.
			let columns = VideoEpisodeDrawerDisplayMode.partGridColumnCount(pages: pages, isRegularWidth: regular)
			let showsSubtitle = columns <= 3 && pages.contains {
				!$0.part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			}
			let rows = pages.compactMap { page -> Row? in
				guard VideoEpisodeDrawerDisplayMode.matchesPart(page, query: query) else { return nil }
				let title = page.part.trimmingCharacters(in: .whitespacesAndNewlines)
				let badge = "P\(page.page)"
				let item = UIKitVideoEpisodeItem(
					id: String(page.cid), isCurrent: currentCid == page.cid,
					kind: .part(badge: badge, title: title.isEmpty ? badge : title, subtitle: title,
								showsGridSubtitle: showsSubtitle,
								durationText: page.duration > 0 ? FormatUtils.duration(page.duration) : nil)
				)
				return Row(item: item, selection: .part(page))
			}
			return Snapshot(rows: rows, columns: columns, activeID: String(currentCid),
							contextKey: "\(mode.rawValue)-\(query.isEmpty)")
		case let .season(_, aid, cid, owner):
			let active = episodes
			let current = active.first { $0.aid == aid && (cid == nil || $0.cid == cid) }
				?? active.first { $0.aid == aid }
			let activeID = current.map { "\($0.id)-\($0.cid)" }
			let rows = active.enumerated().compactMap { offset, episode -> Row? in
				let number = offset + 1
				guard VideoEpisodeDrawerDisplayMode.matchesSeasonEpisode(episode, index: number, query: query) else {
					return nil
				}
				let id = "\(episode.id)-\(episode.cid)"
				let meta = episode.arc?.stat?.view.map { String(localized: "\(FormatUtils.viewCount($0)) plays") } ?? owner
				let duration = episode.durationSeconds ?? 0
				let item = UIKitVideoEpisodeItem(
					id: id, isCurrent: id == activeID,
					kind: .seasonEpisode(badge: "EP\(number)", title: episode.displayTitle,
										 metaText: meta, coverURL: episode.coverURL,
										 durationText: duration > 0 ? FormatUtils.duration(duration) : nil)
				)
				return Row(item: item, selection: .episode(episode))
			}
			return Snapshot(rows: rows, columns: regular ? 3 : 2, activeID: activeID,
							contextKey: "\(mode.rawValue)-\(sectionID ?? 0)-\(query.isEmpty)")
		}
	}
}
