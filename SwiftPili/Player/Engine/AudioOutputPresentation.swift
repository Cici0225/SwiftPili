import Foundation

struct MediaAudioPresentationTiming: Sendable, Equatable {
	enum Basis: Sendable, Equatable {
		case unavailable
		case logical
		case processingOnly
		case outputPipeline
	}

	let basis: Basis
	let wallLatencySeconds: TimeInterval
	let appliedRate: Float
	let contentTimeOffset: TimeInterval

	static let unavailable = Self(basis: .unavailable)
	static let logical = Self(basis: .logical)

	private init(basis: Basis) {
		self.basis = basis
		wallLatencySeconds = 0
		appliedRate = 0
		contentTimeOffset = 0
	}

	init(outputLatency: TimeInterval, processingLatency: TimeInterval, appliedRate: Float) {
		let hasOutputLatency = outputLatency.isFinite && outputLatency > 0
		let wall = hasOutputLatency ? outputLatency : processingLatency
		let content = wall * TimeInterval(appliedRate)
		guard wall.isFinite, wall >= 0, appliedRate.isFinite, appliedRate >= 0,
			  content.isFinite else {
			self = .unavailable
			return
		}
		basis = hasOutputLatency ? .outputPipeline : .processingOnly
		wallLatencySeconds = wall
		self.appliedRate = appliedRate
		contentTimeOffset = content
	}

	var isAvailable: Bool { basis != .unavailable }
}

struct MediaAudioPresentationSnapshot: Sendable {
	let timing: MediaAudioPresentationTiming
	let mediaTime: TimeInterval

	init(
		contentTime: TimeInterval,
		timing: MediaAudioPresentationTiming,
		userAudioDelaySeconds: TimeInterval = 0
	) {
		self.timing = timing
		// Positive user delay presents audio later, so the display clock is
		// pinned further behind content time; negative delay moves it ahead.
		// The combined offset may go negative, unlike hardware latency alone.
		let delay = userAudioDelaySeconds.isFinite
			? min(2, max(-2, userAudioDelaySeconds)) : 0
		let safeContent = contentTime.isFinite ? max(0, contentTime) : 0
		mediaTime = max(0, safeContent - timing.contentTimeOffset - delay)
	}
}
