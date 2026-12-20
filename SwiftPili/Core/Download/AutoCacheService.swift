import BackgroundTasks
import Foundation
import Observation
import UIKit

/// Opt-in caching of new uploads from selected followed creators. Runs when the app becomes
/// active (throttled) and opportunistically in a charging + network `BGProcessingTask`.
@MainActor
@Observable
final class AutoCacheService {
	static let shared = AutoCacheService()
	nonisolated static let taskIdentifier = "com.swiftpili.app.autocache"

	struct Creator: Codable, Equatable, Sendable {
		var name: String
		/// Newest upload already seen; nil until the first check sets the baseline.
		var lastSeenPubdate: Int?
	}

	enum Keys {
		static let enabled = "auto_cache_enabled"
		static let creators = "auto_cache_creators_v1"
		static let wifiOnly = "auto_cache_wifi_only"
		static let maxPerRun = "auto_cache_max_per_run"
		static let maxMinutes = "auto_cache_max_minutes"
		static let retentionDays = "auto_cache_retention_days"
		static let cached = "auto_cache_items_v1"
		static let lastRun = "auto_cache_last_run"
	}

	static let maxPerRunChoices = [1, 3, 5, 10]
	static let maxMinutesChoices = [0, 15, 30, 60, 120]
	static let retentionChoices = [0, 3, 7, 14, 30]
	private static let foregroundInterval: TimeInterval = 2 * 3600

	var isEnabled: Bool {
		didSet {
			defaults.set(isEnabled, forKey: Keys.enabled)
			if isEnabled { scheduleBackgroundRun() } else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier) }
		}
	}
	var wifiOnly: Bool { didSet { defaults.set(wifiOnly, forKey: Keys.wifiOnly) } }
	var maxPerRun: Int { didSet { defaults.set(maxPerRun, forKey: Keys.maxPerRun) } }
	var maxMinutes: Int { didSet { defaults.set(maxMinutes, forKey: Keys.maxMinutes) } }
	var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: Keys.retentionDays) } }
	private(set) var creators: [Int: Creator] { didSet { persist(creators, key: Keys.creators) } }
	/// Download IDs this service started, with their start date, so cleanup never touches manual downloads.
	private(set) var cachedItems: [String: Date] { didSet { persist(cachedItems, key: Keys.cached) } }
	private(set) var isRunning = false

	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored var fetchUploads: @Sendable (Int) async throws -> [UserVideoResult.UserVideoItem] = { mid in
		try await MessageAPI.getUserVideos(mid: mid, pn: 1, ps: 10).list?.vlist ?? []
	}
	@ObservationIgnored var enqueue: @MainActor (UserVideoResult.UserVideoItem, String, Int) async -> String? = {
		await AutoCacheService.startDownload($0, ownerName: $1, ownerMid: $2)
	}
	@ObservationIgnored var networkIsAllowed: () -> Bool = {
		!(UserDefaults.standard.object(forKey: Keys.wifiOnly) as? Bool ?? true) || PlayerViewModel.currentNetwork == .wifi
	}

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		isEnabled = defaults.bool(forKey: Keys.enabled)
		wifiOnly = defaults.object(forKey: Keys.wifiOnly) as? Bool ?? true
		maxPerRun = defaults.object(forKey: Keys.maxPerRun) as? Int ?? 3
		maxMinutes = defaults.object(forKey: Keys.maxMinutes) as? Int ?? 60
		retentionDays = defaults.object(forKey: Keys.retentionDays) as? Int ?? 7
		creators = Self.load([Int: Creator].self, key: Keys.creators, defaults: defaults) ?? [:]
		cachedItems = Self.load([String: Date].self, key: Keys.cached, defaults: defaults) ?? [:]
	}

	// MARK: Creators

	func isTracking(_ mid: Int) -> Bool { creators[mid] != nil }

	func setTracking(_ tracking: Bool, mid: Int, name: String) {
		guard mid > 0 else { return }
		if tracking {
			if creators[mid] == nil { creators[mid] = Creator(name: name, lastSeenPubdate: nil) }
		} else {
			creators.removeValue(forKey: mid)
		}
	}

	func removeAllCreators() { creators.removeAll() }

	// MARK: Running

	func runIfDue(now: Date = .now) {
		let last = defaults.object(forKey: Keys.lastRun) as? Date ?? .distantPast
		guard now.timeIntervalSince(last) >= Self.foregroundInterval else { return }
		Task { await run(now: now) }
	}

	/// Returns the number of downloads started.
	@discardableResult
	func run(now: Date = .now) async -> Int {
		guard isEnabled, !isRunning, AuthManager.shared.isLoggedIn || !creators.isEmpty else { return 0 }
		cleanUpExpired(now: now)
		guard !creators.isEmpty, networkIsAllowed() else { return 0 }
		isRunning = true
		defer { isRunning = false }
		defaults.set(now, forKey: Keys.lastRun)
		var started = 0
		for (mid, creator) in creators.sorted(by: { $0.key < $1.key }) {
			guard started < maxPerRun, !Task.isCancelled else { break }
			guard let uploads = try? await fetchUploads(mid) else { continue }
			let newest = uploads.compactMap(\.created).max()
			guard let baseline = creator.lastSeenPubdate else {
				creators[mid]?.lastSeenPubdate = newest ?? Int(now.timeIntervalSince1970)
				continue
			}
			let fresh = uploads
				.filter { ($0.created ?? 0) > baseline }
				.filter { maxMinutes == 0 || FormatUtils.parseDurationSeconds($0.length) <= maxMinutes * 60 }
				.sorted { ($0.created ?? 0) < ($1.created ?? 0) }
			for item in fresh where started < maxPerRun {
				if let id = await enqueue(item, creator.name, mid) {
					cachedItems[id] = now
					started += 1
				}
			}
			if let newest, newest > baseline { creators[mid]?.lastSeenPubdate = newest }
			try? await Task.sleep(for: .milliseconds(800))
		}
		return started
	}

	func cleanUpExpired(now: Date = .now) {
		guard retentionDays > 0 else { return }
		let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86_400)
		for (id, date) in cachedItems where date < cutoff {
			if let split = id.lastIndex(of: "_"), let cid = Int(id[id.index(after: split)...]),
			   let video = DownloadManager.shared.existing(bvid: String(id[..<split]), cid: cid) {
				_ = DownloadManager.shared.delete(video)
			}
			cachedItems.removeValue(forKey: id)
		}
	}

	private static func startDownload(_ item: UserVideoResult.UserVideoItem, ownerName: String, ownerMid: Int) async -> String? {
		guard let bvid = item.bvid, let info = try? await VideoAPI.getVideoInfo(id: .bvid(bvid)), info.cid > 0 else {
			return nil
		}
		let manager = DownloadManager.shared
		guard manager.existing(bvid: info.bvid, cid: info.cid) == nil, !manager.isActive(bvid: info.bvid, cid: info.cid) else {
			return nil
		}
		await manager.startDownload(
			aid: info.aid, cid: info.cid, bvid: info.bvid, title: info.title, coverURL: info.pic,
			ownerName: info.owner.name.isEmpty ? ownerName : info.owner.name,
			durationSeconds: info.duration, quality: PlayerPlaybackPreferences.wifiQuality,
			ownerMid: ownerMid, ownerAvatarURL: info.owner.face
		)
		return manager.isActive(bvid: info.bvid, cid: info.cid) ? "\(info.bvid)_\(info.cid)" : nil
	}

	// MARK: Background task

	/// Must run before the app finishes launching.
	nonisolated static func registerBackgroundTask() {
		BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { task in
			// Delivered on the main queue; the task object never leaves it.
			nonisolated(unsafe) let task = task
			MainActor.assumeIsolated {
				AutoCacheService.shared.handle(task)
			}
		}
		Task { @MainActor in AutoCacheService.shared.observeLifecycle() }
	}

	private func observeLifecycle() {
		NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
											   queue: .main) { _ in
			MainActor.assumeIsolated { AutoCacheService.shared.runIfDue() }
		}
		NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
											   queue: .main) { _ in
			MainActor.assumeIsolated { AutoCacheService.shared.scheduleBackgroundRun() }
		}
	}

	func scheduleBackgroundRun() {
		guard isEnabled, !creators.isEmpty else { return }
		let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
		request.requiresNetworkConnectivity = true
		request.requiresExternalPower = true
		request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
		try? BGTaskScheduler.shared.submit(request)
	}

	private func handle(_ task: BGTask) {
		scheduleBackgroundRun()
		let work = Task { @MainActor in
			let started = await AutoCacheService.shared.run()
			PlayerLog.log("[AutoCache] background run started \(started) download(s)")
			task.setTaskCompleted(success: true)
		}
		task.expirationHandler = {
			work.cancel()
		}
	}

	// MARK: Persistence

	private func persist<T: Encodable>(_ value: T, key: String) {
		if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
	}

	private static func load<T: Decodable>(_ type: T.Type, key: String, defaults: UserDefaults) -> T? {
		defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
	}
}
