import Foundation
import Testing
@testable import SwiftPili

@Suite("Online playback acceleration presets")
struct MultiConnectionPresetTests {
	/// Keep requests in flight until cancellation so we can inspect the first scheduling pass.
	private struct PendingTransport: MultiConnectionTransport {
		func fetch(
			_ request: MultiConnectionFetchRequest, quietGate: MultiConnectionQuietGate,
			options: MultiConnectionFetchOptions,
			consume: @escaping @Sendable (MultiConnectionPrefix) async throws -> Void
		) async throws -> MultiConnectionResponse {
			try await Task.sleep(for: .seconds(60))
			throw CancellationError()
		}
	}

	@Test("Adaptive playback uses the preset's starting level and ceiling on both network classes")
	func adaptiveLimits() {
		let limits: [MultiConnectionPreset: (start: Int, maximum: Int)] = [
			.aggressive: (16, 32), .standard: (8, 32), .gentle: (4, 8)
		]
		for network in [MultiConnectionNetworkClass.wifi, .expensive] {
			for (preset, (start, maximum)) in limits {
				let policy = MultiConnectionPolicy.make(networkClass: network, preset: preset, environment: [:])
				let controller = MultiConnectionConcurrencyController(policy: policy, now: 0)
				#expect(policy.auto)
				#expect(controller.level == start)
				#expect(controller.nextLevel(now: 0, capacity: 64) != nil)
				#expect(controller.ceiling(now: 0, capacity: 64) == maximum)
				#expect(policy.levels.last == maximum)
				let learned = MultiConnectionConcurrencyController(policy: policy, memo: .init(level: 32), now: 0)
				#expect(learned.level == maximum)
				#expect(learned.nextLevel(now: 0, capacity: 64) == nil)
			}
		}
	}

	@Test("A changed setting applies on the next load without changing the current prefetcher")
	func nextLoad() async throws {
		let suite = "test.playback.preset.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let store = MediaByteRangeStore(caps: .init(totalBytes: 64 << 20, backBytesPerKey: 0))
		let url = try #require(URL(string: "https://example.test/video.m4s"))
		let key = try #require(MediaByteRangeStore.Key.key(for: url, contentLength: 16 << 20))
		let track = MultiConnectionPrefetcher.Track(
			key: key, helpers: [url], tier1Hosts: ["example.test"],
			fragments: [
				.init(range: 0..<(8 << 20), startSeconds: 0, durationSeconds: 5),
				.init(range: (8 << 20)..<(16 << 20), startSeconds: 5, durationSeconds: 5)
			], cursor: 0
		)
		let memo = MultiConnectionLadderMemo()
		func load() -> MultiConnectionPrefetcher {
			let policy = MultiConnectionPolicy.make(
				networkClass: .wifi, preset: .load(defaults: defaults), environment: [:]
			)
			return MultiConnectionPrefetcher(
				store: store, tracks: [track], ahead: 60, headers: [:], position: 0, rate: 1,
				transport: PendingTransport(), policy: policy, memo: memo, clock: { 0 }
			)
		}
		let current = load()
		await current.start()
		MultiConnectionPreset.aggressive.save(defaults: defaults)
		#expect(await current.activeRequests == 8)
		await current.cancel()
		let next = load()
		await next.start()
		#expect(await next.activeRequests == 16)
		await next.cancel()
		MultiConnectionPreset.gentle.save(defaults: defaults)
		let gentle = load()
		await gentle.start()
		#expect(await gentle.activeRequests == 4)
		await gentle.cancel()
		#expect(!MultiConnectionFeatureGate.isEnabled(defaults: defaults))
		#expect(!MultiConnectionFeatureGate.cellularEnabled(defaults: defaults))
	}

	@Test("Learned levels are independent, but a refusal limits all presets on the same network")
	func scopedLearningAndSharedCooldown() {
		let memo = MultiConnectionLadderMemo()
		let standard = MultiConnectionPolicy.make(networkClass: .wifi, preset: .standard, environment: [:])
		let gentle = MultiConnectionPolicy.make(networkClass: .wifi, preset: .gentle, environment: [:])
		let aggressive = MultiConnectionPolicy.make(networkClass: .wifi, preset: .aggressive, environment: [:])
		let cellular = MultiConnectionPolicy.make(networkClass: .expensive, preset: .aggressive, environment: [:])
		let download = SegmentedFileDownloader.makePolicy(
			profile: .standardVideo, isCellular: false, verifiedAPIHosts: []
		)
		#expect(download.startLevel == 6 && download.totalBound == 16)
		let generation = memo.entryAndGeneration(for: standard).generation
		func controller(_ policy: MultiConnectionPolicy, at now: TimeInterval) -> MultiConnectionConcurrencyController {
			.init(policy: policy, memo: memo.entryAndGeneration(for: policy).entry, now: now)
		}
		memo.store(.init(level: 24), for: standard, generation: generation, now: 0)
		memo.store(.init(level: 12), for: download, generation: generation, now: 0)
		#expect(controller(standard, at: 1).level == 24)
		#expect(controller(download, at: 1).level == 12)
		#expect(controller(aggressive, at: 1).level == 16)
		var throttled = controller(gentle, at: 1)
		#expect(throttled.level == 4)
		_ = throttled.noteRefusal(now: 2)
		memo.store(throttled.memo, for: gentle, generation: generation, now: 2)
		// A download already in progress must not discard the newer refusal.
		memo.store(.init(level: 8), for: download, generation: generation, now: 3)
		#expect(controller(aggressive, at: 4).level == 3)
		#expect(controller(standard, at: 4).level == 3)
		#expect(controller(cellular, at: 4).level == 16)
		#expect(controller(aggressive, at: 303).level == 16)
		#expect(controller(standard, at: 303).level == 24)
		#expect(controller(download, at: 303).level == 8)
		memo.reset()
		let stored = memo.store(throttled.memo, for: gentle, generation: generation, now: 5)
		#expect(!stored)
		#expect(controller(standard, at: 5).level == 8)
	}

	@MainActor
	@Test("Backup restores the preset, while missing and unknown presets resolve to standard")
	func backupCompatibility() throws {
		let suite = "test.backup.preset.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
		defer { try? FileManager.default.removeItem(at: file) }
		let filters = LocalContentFilterStore(storageURL: file, userDefaults: defaults, observesCloudBlocklist: false)
		func export() throws -> AppConfigurationBackupDocument {
			let data = try AppConfigurationBackupStore.exportJSONData(defaults: defaults, contentFilterStore: filters)
			return try AppConfigurationBackupStore.decodeBackup(from: data)
		}
		func restore(
			_ document: AppConfigurationBackupDocument, mode: AppConfigurationImportMode = .overwriteAll
		) throws {
			try AppConfigurationBackupStore.importBackup(
				document, mode: mode, defaults: defaults, contentFilterStore: filters, refreshLiveStores: false
			)
		}
		defaults.set(true, forKey: MultiConnectionFeatureGate.defaultsKey)
		let legacy = try export()
		#expect(MultiConnectionPreset.load(defaults: defaults) == .standard)
		MultiConnectionPreset.gentle.save(defaults: defaults)
		let saved = try export()
		defaults.set("unknown", forKey: MultiConnectionPreset.defaultsKey)
		#expect(MultiConnectionPreset.load(defaults: defaults) == .standard)
		try restore(saved)
		#expect(MultiConnectionPreset.load(defaults: defaults) == .gentle)
		try restore(legacy, mode: .mergeRulesOnly)
		#expect(MultiConnectionPreset.load(defaults: defaults) == .gentle)
		try restore(legacy)
		#expect(MultiConnectionPreset.load(defaults: defaults) == .standard)
		#expect(defaults.bool(forKey: MultiConnectionFeatureGate.defaultsKey))
	}
}
