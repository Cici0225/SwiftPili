import Foundation
import Observation

extension DanmakuElem {
	var listText: String {
		if renderKind == .advanced, let script = DanmakuAdvancedScript.parse(content) { return script.text }
		return content
	}
}

/// Loads the whole danmaku pool for the current part, separately from the render window that evicts distant segments,
/// plus archived pools by date when signed in.
@MainActor
@Observable
final class DanmakuListModel {
	enum Phase: Equatable {
		case loading(loaded: Int, total: Int)
		case ready
		case failed
		case unavailable
	}

	struct Source: Equatable, Sendable {
		let oid: Int
		let duration: TimeInterval
		let pageSeconds: TimeInterval
		let offlineDirectory: URL?
		let isOfflineOnly: Bool
	}

	typealias SegmentFetcher = @Sendable (Int, Int) async throws -> [DanmakuElem]
	typealias HistoryFetcher = @Sendable (Int, String) async throws -> [DanmakuElem]

	private(set) var phase: Phase = .unavailable
	private(set) var rows: [DanmakuElem] = []
	private(set) var historyDate: String?
	private(set) var isLoadingHistory = false
	var query = "" { didSet { if oldValue != query { rebuild() } } }
	var showsBlocked = false { didSet { if oldValue != showsBlocked { rebuild() } } }

	let source: Source?
	@ObservationIgnored private var liveElements: [DanmakuElem] = []
	@ObservationIgnored private var historyElements: [DanmakuElem] = []
	@ObservationIgnored private var historyDates: [String: [String]] = [:]
	@ObservationIgnored private var loadTask: Task<Void, Never>?
	@ObservationIgnored private var historyTask: Task<Void, Never>?
	@ObservationIgnored private var seed: [Int: [DanmakuElem]]
	@ObservationIgnored var fetchSegment: SegmentFetcher
	@ObservationIgnored var fetchHistory: HistoryFetcher
	@ObservationIgnored var onHistoryApplied: (([DanmakuElem]?, String?) -> Void)?
	@ObservationIgnored var isSignedIn: () -> Bool = { AuthManager.shared.isLoggedIn }
	private static let concurrency = 2

	init(source: Source?, seed: [Int: [DanmakuElem]] = [:]) {
		self.source = source
		self.seed = seed
		fetchSegment = { oid, index in
			if let directory = source?.offlineDirectory,
			   let url = DanmakuSegmentStore.resolveOfflineSegmentFileURL(in: directory, segmentIndex: index),
			   let data = try? Data(contentsOf: url) {
				return try await DanmakuAPI.decodeElements(data)
			}
			if source?.isOfflineOnly == true { return [] }
			return try await DanmakuAPI.decodeElements(DanmakuAPI.segment(oid: oid, segmentIndex: index))
		}
		fetchHistory = { oid, date in
			try await DanmakuAPI.decodeElements(DanmakuAPI.historySegment(oid: oid, date: date))
		}
	}

	convenience init(player: PlayerViewModel) {
		let offline = player.hasRegisteredOfflineDanmaku
		let oid = player.danmakuSessionLedger.liveSession(for: player.currentCid)?.oid ?? player.currentCid
		let store = player.danmakuStore
		let supported = DanmakuFeatureGate.isEnabled() && (player.mode == .vod || offline)
		let source = oid.flatMap { oid -> Source? in
			guard supported, player.duration.isFinite, player.duration > 0 else { return nil }
			return Source(
				oid: oid, duration: player.duration,
				pageSeconds: store?.pageSeconds ?? DanmakuSegmentWindow.segmentSeconds,
				offlineDirectory: offline ? DanmakuSegmentStore.offlineDirectory(forOID: oid) : nil,
				isOfflineOnly: offline
			)
		}
		var seed: [Int: [DanmakuElem]] = [:]
		if store?.historyDate == nil {
			for (index, segment) in store?.segments ?? [:] { seed[index] = segment.elements }
		}
		self.init(source: source, seed: seed)
		historyDate = store?.historyDate
		onHistoryApplied = { [weak player] elements, date in player?.applyHistoryDanmaku(elements, date: date) }
	}

	var canBrowseHistory: Bool {
		source?.isOfflineOnly == false && isSignedIn()
	}

	var totalCount: Int { historyDate == nil ? liveElements.count : historyElements.count }

	func load() {
		guard loadTask == nil, let source else {
			if source == nil { phase = .unavailable }
			return
		}
		let total = DanmakuSegmentWindow.lastIndex(duration: source.duration, pageSeconds: source.pageSeconds)
			?? max(1, Int((source.duration / source.pageSeconds).rounded(.up)))
		let indices = Array(1 ... max(1, total))
		phase = .loading(loaded: 0, total: indices.count)
		loadTask = Task { @MainActor [weak self] in
			guard let self else { return }
			var results = self.seed.filter { indices.contains($0.key) }
			self.seed = [:]
			var failures = 0
			let missing = indices.filter { results[$0] == nil }
			self.phase = .loading(loaded: results.count, total: indices.count)
			let fetch = self.fetchSegment
			var pending = missing[...]
			await withTaskGroup(of: (Int, [DanmakuElem]?).self) { group in
				for _ in 0 ..< Self.concurrency {
					guard let index = pending.popFirst() else { break }
					group.addTask { (index, try? await fetch(source.oid, index)) }
				}
				for await (index, elements) in group {
					if let elements { results[index] = elements } else { failures += 1 }
					guard !Task.isCancelled else { continue }
					self.phase = .loading(loaded: results.count + failures, total: indices.count)
					if let next = pending.popFirst() {
						group.addTask { (next, try? await fetch(source.oid, next)) }
					}
				}
			}
			guard !Task.isCancelled else { return }
			self.liveElements = Self.merge(results.values.flatMap { $0 })
			self.phase = results.isEmpty && failures > 0 ? .failed : .ready
			self.loadTask = nil
			if self.historyDate == nil { self.rebuild() }
		}
	}

	func retry() {
		loadTask?.cancel()
		loadTask = nil
		load()
	}

	func cancel() {
		loadTask?.cancel()
		loadTask = nil
		historyTask?.cancel()
		historyTask = nil
	}

	/// Days with archived danmaku for `month` (`yyyy-MM`), cached per month.
	func availableDates(month: String) async -> [String] {
		if let cached = historyDates[month] { return cached }
		guard let source, canBrowseHistory else { return [] }
		let dates = (try? await DanmakuAPI.historyDates(oid: source.oid, month: month)) ?? []
		historyDates[month] = dates
		return dates
	}

	func selectHistory(date: String?) {
		historyTask?.cancel()
		guard let date else {
			historyTask = nil
			isLoadingHistory = false
			historyDate = nil
			historyElements = []
			onHistoryApplied?(nil, nil)
			rebuild()
			return
		}
		guard let source, canBrowseHistory else { return }
		isLoadingHistory = true
		let fetch = fetchHistory
		historyTask = Task { @MainActor [weak self] in
			let elements = try? await fetch(source.oid, date)
			guard !Task.isCancelled, let self else { return }
			self.isLoadingHistory = false
			self.historyTask = nil
			guard let elements else {
				AppNoticeCenter.shared.showError(String(localized: "Failed to load history danmaku"))
				return
			}
			self.historyElements = Self.merge(elements)
			self.historyDate = date
			self.onHistoryApplied?(self.historyElements, date)
			self.rebuild()
		}
	}

	func isBlocked(_ elem: DanmakuElem, preferences: DanmakuRenderPreferences = .load()) -> Bool {
		!elem.isSelfSent && preferences.shouldHide(text: elem.listText, senderHash: elem.midHash)
	}

	func rebuild() {
		let base = historyDate == nil ? liveElements : historyElements
		let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
		let preferences = DanmakuRenderPreferences.load()
		rows = base.filter { elem in
			guard term.isEmpty || elem.listText.localizedStandardContains(term) else { return false }
			return showsBlocked || !isBlocked(elem, preferences: preferences)
		}
	}

	/// Index of the last row at or before `time`, for follow-playback scrolling.
	func rowIndex(at time: TimeInterval) -> Int? {
		guard !rows.isEmpty else { return nil }
		var low = 0
		var high = rows.count
		while low < high {
			let mid = (low + high) / 2
			if rows[mid].progress <= time { low = mid + 1 } else { high = mid }
		}
		return max(0, low - 1)
	}

	static func merge(_ elements: [DanmakuElem]) -> [DanmakuElem] {
		var seen = Set<String>()
		var unique: [DanmakuElem] = []
		unique.reserveCapacity(elements.count)
		for elem in elements where elem.renderKind != .unsupported {
			if let key = elem.identityKey, !seen.insert(key).inserted { continue }
			unique.append(elem)
		}
		unique.sort { $0.progress < $1.progress }
		return unique
	}
}
