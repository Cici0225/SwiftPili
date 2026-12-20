import AppIntents
import Foundation
import Observation

/// Distraction filters applied while a system Focus with the SwiftPili filter is active.
@MainActor
@Observable
final class FocusFilterState {
	static let shared = FocusFilterState()

	struct Configuration: Codable, Equatable, Sendable {
		var hidesHome = false
		var hidesMoments = false
		var hidesLive = false
		var stopsAutoplay = false

		var isActive: Bool { hidesHome || hidesMoments || hidesLive || stopsAutoplay }
	}

	static let defaultsKey = "focus_filter_configuration_v1"

	private(set) var configuration: Configuration
	@ObservationIgnored private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		configuration = defaults.data(forKey: Self.defaultsKey)
			.flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
	}

	var hiddenTabs: Set<AppTab> {
		var tabs: Set<AppTab> = []
		if configuration.hidesHome { tabs.insert(.home) }
		if configuration.hidesMoments { tabs.insert(.dynamics) }
		if configuration.hidesLive { tabs.insert(.live) }
		return tabs
	}

	func apply(_ next: Configuration) {
		guard next != configuration else { return }
		configuration = next
		if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.defaultsKey) }
	}
}

/// Exposed in Settings > Focus > Focus Filters. The system calls `perform()` with default
/// (all-off) values when the Focus ends, which restores every tab.
struct SwiftPiliFocusFilter: SetFocusFilterIntent {
	static let title: LocalizedStringResource = "SwiftPili Focus Filter"
	static let description: IntentDescription? = IntentDescription(
		"Hide distracting sections and stop autoplay while this Focus is on."
	)

	@Parameter(title: "Hide Home Feed", default: false)
	var hidesHome: Bool

	@Parameter(title: "Hide Moments", default: false)
	var hidesMoments: Bool

	@Parameter(title: "Hide Live", default: false)
	var hidesLive: Bool

	@Parameter(title: "Stop Autoplay", default: false)
	var stopsAutoplay: Bool

	var displayRepresentation: DisplayRepresentation {
		var parts: [String] = []
		if hidesHome { parts.append(String(localized: "Home")) }
		if hidesMoments { parts.append(String(localized: "Moments")) }
		if hidesLive { parts.append(String(localized: "Live")) }
		if stopsAutoplay { parts.append(String(localized: "Autoplay")) }
		let subtitle = parts.isEmpty ? String(localized: "No changes") : parts.formatted(.list(type: .and))
		return DisplayRepresentation(title: "SwiftPili", subtitle: LocalizedStringResource(stringLiteral: subtitle))
	}

	@MainActor
	func perform() async throws -> some IntentResult {
		FocusFilterState.shared.apply(.init(hidesHome: hidesHome, hidesMoments: hidesMoments,
											hidesLive: hidesLive, stopsAutoplay: stopsAutoplay))
		return .result()
	}
}

extension PlayerViewModel {
	/// "Play next" downgrades to "pause at end" while a Focus filter stops autoplay.
	var effectivePlaybackOrder: PlaybackOrder {
		if playbackOrder == .playNext, FocusFilterState.shared.configuration.stopsAutoplay { return .pauseAtEnd }
		return playbackOrder
	}
}
