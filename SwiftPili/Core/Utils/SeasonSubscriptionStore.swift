import Foundation
import Observation

/// Collection subscription state shared by the episode drawer and creator pages.
@MainActor
@Observable
final class SeasonSubscriptionStore {
	static let shared = SeasonSubscriptionStore()

	typealias AccountSource = BlocklistManager.AccountSource

	private(set) var states: [Int: Bool] = [:]
	private(set) var pending: Set<Int> = []
	@ObservationIgnored private var resolving: Set<Int> = []
	@ObservationIgnored private var source: AccountSource?

	init() {}

	/// Pure read; safe inside `ObservationBinder.derive`.
	func isSubscribed(_ seasonId: Int) -> Bool? {
		states[seasonId]
	}

	func isPending(_ seasonId: Int) -> Bool {
		pending.contains(seasonId)
	}

	/// Resolves the state lazily from any archive that belongs to the season.
	func resolve(seasonId: Int, aid: Int) {
		guard seasonId > 0, aid > 0 else { return }
		syncAccount()
		guard let source, states[seasonId] == nil, !resolving.contains(seasonId) else { return }
		resolving.insert(seasonId)
		Task { @MainActor [weak self] in
			let result = try? await UserAPI.archiveRelation(aid: aid)
			guard let self else { return }
			self.resolving.remove(seasonId)
			guard self.currentSource() == source, let subscribed = result?.seasonFav else { return }
			self.states[seasonId] = subscribed
		}
	}

	/// Returns the new state, or nil when the request was rejected or failed.
	@discardableResult
	func toggle(seasonId: Int) async -> Bool? {
		syncAccount()
		guard let source else {
			AppNoticeCenter.shared.show(String(localized: "Sign in to subscribe"), style: .warning)
			return nil
		}
		guard !pending.contains(seasonId) else { return nil }
		let target = !(states[seasonId] ?? false)
		pending.insert(seasonId)
		defer { pending.remove(seasonId) }
		do {
			if target {
				try await UserAPI.collectFavoriteSeason(seasonId: seasonId)
			} else {
				try await UserAPI.uncollectFavoriteSeason(seasonId: seasonId)
			}
			guard currentSource() == source else { return nil }
			states[seasonId] = target
			AppNoticeCenter.shared.show(
				target ? String(localized: "Collection subscribed") : String(localized: "Unsubscribed"),
				style: .success
			)
			return target
		} catch {
			guard currentSource() == source else { return nil }
			AppNoticeCenter.shared.showError(error.localizedDescription)
			return nil
		}
	}

	func record(seasonId: Int, subscribed: Bool) {
		syncAccount()
		guard source != nil else { return }
		states[seasonId] = subscribed
	}

	private func currentSource() -> AccountSource? {
		AccountSource.capture()
	}

	private func syncAccount() {
		let current = currentSource()
		guard current != source else { return }
		source = current
		resolving.removeAll()
		if !states.isEmpty { states.removeAll() }
	}
}
