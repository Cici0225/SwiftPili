import Foundation
import Testing
@testable import SwiftPili

@MainActor
@Suite("Per-creator playback memory")
struct PlaybackMemoryTests {
	private func makeStore() -> (PlaybackMemoryStore, UserDefaults) {
		let suite = "PlaybackMemoryTests.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return (PlaybackMemoryStore(defaults: defaults), defaults)
	}

	@Test func defaultsToSavedRulesWithQuality() {
		let (store, _) = makeStore()
		#expect(store.mode == .manual)
		#expect(store.includesQuality)
		#expect(store.rules.isEmpty)
	}

	@Test func subjectsResolveBySeasonEpisodeBeforeUploader() {
		let (store, _) = makeStore()
		store.noteUploader(aid: 10, mid: 7, name: "Creator")
		store.noteSeason(id: 3, title: "Anime", episodeIDs: [101, 102])
		#expect(store.subject(aid: 10, episodeID: nil) == .uploader(mid: 7, name: "Creator"))
		#expect(store.subject(aid: 10, episodeID: 102) == .season(id: 3, title: "Anime"))
		#expect(store.subject(aid: 11, episodeID: 999) == nil)
	}

	@Test func savedRulesPersistAndRespectModeAndQualityToggle() {
		let (store, defaults) = makeStore()
		let creator = PlaybackMemoryStore.Subject.uploader(mid: 7, name: "Creator")
		store.save(creator, speed: 1.5, quality: 120)
		#expect(store.rule(for: creator)?.speed == 1.5)
		#expect(store.preferredQuality(for: creator, network: .wifi) == 120)
		#expect(store.preferredQuality(for: creator, network: .cellular) == nil)
		#expect(PlaybackMemoryStore(defaults: defaults).rule(for: creator)?.speed == 1.5)

		store.includesQuality = false
		#expect(store.preferredQuality(for: creator, network: .wifi) == nil)
		store.save(creator, speed: 2, quality: 80)
		#expect(store.rule(for: creator)?.quality == nil)

		store.mode = .off
		#expect(store.rule(for: creator) == nil)
		store.mode = .manual
		store.forget(creator)
		#expect(store.rule(for: creator) == nil)
		store.save(creator, speed: -1, quality: nil)
		#expect(store.rules.isEmpty)
	}

	@Test func automaticModeRecordsUserChosenSpeedsOnly() {
		let (store, _) = makeStore()
		let series = PlaybackMemoryStore.Subject.season(id: 3, title: "Anime")
		store.recordUserSpeed(1.25, for: series)
		#expect(store.rules.isEmpty)
		store.mode = .automatic
		store.recordUserSpeed(1.25, for: series)
		#expect(store.rule(for: series)?.speed == 1.25)
		#expect(store.appliedKey == series.key)
		store.forgetAll()
		#expect(store.rules.isEmpty)
	}

	@Test func playbackSettingsExposeMemorySection() {
		let (store, _) = makeStore()
		let page = SettingsCategoryController(screen: .category(.playbackBehavior))
		let section = page.playbackMemorySection(store: store)
		#expect(section.title == String(localized: "Per-Creator Preferences"))
		#expect(section.rows.count == 3)
		#expect(section.rows[2].enabled == false)
		store.save(.uploader(mid: 1, name: "A"), speed: 2, quality: nil)
		#expect(page.playbackMemorySection(store: store).rows[2].value == "1")
		#expect(SettingsSearchCatalog.search("记忆倍速").contains { $0.id == "playback.playbackMemory" })
	}
}
