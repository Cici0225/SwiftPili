import CoreMedia
import CoreVideo
import Foundation
import os

/// Dynamic, lead-matched, memory-pressure-aware output pool limits and steady presentation lookahead.
enum VideoEnhancementPoolLimits {
	struct Sizing: Equatable, Sendable {
		let lead: TimeInterval
		let superResolutionFrames: Int
		let interpolationPairsPerPhase: Int

		func interpolationFrames(phaseCount: Int) -> Int {
			max(1, phaseCount) * interpolationPairsPerPhase
		}
	}

	static let defaultLead: TimeInterval = 0.30
	static let forceLead: TimeInterval = 0.45

	private struct State: Equatable, Sendable {
		var roundedSourceFPS: Int = 30
		var roundedOutputFPS: Int = 60
		var maxPhasesPerPair: Int = 1
		var underMemoryPressure: Bool = false
		var forceFrameInterpolation: Bool = false
		var sizing: Sizing = VideoEnhancementPoolLimits.computeSizing(
			sourceFPS: 30,
			outputFPS: 60,
			maxPhasesPerPair: 1,
			underMemoryPressure: false,
			forceFrameInterpolation: false
		)
	}

	private static let state = OSAllocatedUnfairLock(initialState: State())

	static func computeSizing(
		sourceFPS: Double,
		outputFPS: Double,
		maxPhasesPerPair: Int,
		underMemoryPressure: Bool,
		forceFrameInterpolation: Bool = false
	) -> Sizing {
		let safeSourceFPS = (sourceFPS.isFinite && sourceFPS > 0) ? min(max(sourceFPS, 1), 240) : 30
		let safeOutputFPS = (outputFPS.isFinite && outputFPS > 0)
			? min(max(outputFPS, safeSourceFPS), 240)
			: safeSourceFPS
		let safePhases = max(0, min(maxPhasesPerPair, VideoFrameInterpolationPlan.maximumPhasesPerPair))

		let effectivePressure = underMemoryPressure && !forceFrameInterpolation
		let lead: TimeInterval
		if effectivePressure {
			lead = 0.16
		} else if forceFrameInterpolation {
			lead = Self.forceLead
		} else {
			lead = Self.defaultLead
		}

		let srFrames: Int
		let interpPairs: Int
		if effectivePressure {
			srFrames = min(26, max(8, Int(ceil((lead + 0.08) * safeOutputFPS)) + 2 * safePhases + 3))
			interpPairs = min(12, max(5, Int(ceil((lead + 0.08) * safeSourceFPS)) + 4))
		} else if forceFrameInterpolation {
			srFrames = min(76, max(16, Int(ceil((lead + 0.12) * safeOutputFPS)) + 2 * safePhases + 6))
			interpPairs = min(28, max(12, Int(ceil((lead + 0.12) * safeSourceFPS)) + 7))
		} else {
			srFrames = min(56, max(12, Int(ceil((lead + 0.10) * safeOutputFPS)) + 2 * safePhases + 4))
			interpPairs = min(20, max(8, Int(ceil((lead + 0.10) * safeSourceFPS)) + 5))
		}

		return Sizing(
			lead: lead,
			superResolutionFrames: srFrames,
			interpolationPairsPerPhase: interpPairs
		)
	}

	static func configure(
		sourceFPS: Double,
		outputFPS: Double,
		maxPhasesPerPair: Int,
		underMemoryPressure: Bool = VideoEnhancementGuardrails.isUnderMemoryPressure,
		forceFrameInterpolation: Bool = false
	) {
		let safeSourceFPS = (sourceFPS.isFinite && sourceFPS > 0) ? min(max(sourceFPS, 1), 240) : 30
		let safeOutputFPS = (outputFPS.isFinite && outputFPS > 0)
			? min(max(outputFPS, safeSourceFPS), 240)
			: safeSourceFPS
		let roundedSource = Int(safeSourceFPS.rounded())
		let roundedOutput = Int(safeOutputFPS.rounded())
		let safePhases = max(0, min(maxPhasesPerPair, VideoFrameInterpolationPlan.maximumPhasesPerPair))

		state.withLock { current in
			guard current.roundedSourceFPS != roundedSource
				|| current.roundedOutputFPS != roundedOutput
				|| current.maxPhasesPerPair != safePhases
				|| current.underMemoryPressure != underMemoryPressure
				|| current.forceFrameInterpolation != forceFrameInterpolation else {
				return
			}
			current.roundedSourceFPS = roundedSource
			current.roundedOutputFPS = roundedOutput
			current.maxPhasesPerPair = safePhases
			current.underMemoryPressure = underMemoryPressure
			current.forceFrameInterpolation = forceFrameInterpolation
			current.sizing = computeSizing(
				sourceFPS: Double(roundedSource),
				outputFPS: Double(roundedOutput),
				maxPhasesPerPair: safePhases,
				underMemoryPressure: underMemoryPressure,
				forceFrameInterpolation: forceFrameInterpolation
			)
		}
	}

	static func reset() {
		state.withLock { $0 = State() }
	}

	private static func currentSizing() -> Sizing {
		let livePressure = VideoEnhancementGuardrails.isUnderMemoryPressure
		return state.withLock { current in
			if livePressure, !current.underMemoryPressure, !current.forceFrameInterpolation {
				return computeSizing(
					sourceFPS: Double(current.roundedSourceFPS),
					outputFPS: Double(current.roundedOutputFPS),
					maxPhasesPerPair: current.maxPhasesPerPair,
					underMemoryPressure: true,
					forceFrameInterpolation: false
				)
			}
			return current.sizing
		}
	}

	static var currentLead: TimeInterval {
		currentSizing().lead
	}

	static var superResolutionFrames: Int {
		currentSizing().superResolutionFrames
	}

	static func interpolationFrames(phaseCount: Int) -> Int {
		currentSizing().interpolationFrames(phaseCount: phaseCount)
	}
}

struct PostProcessFrameBox: @unchecked Sendable {
	let frame: MediaVideoFrame
}

struct EnhancementFrameIdentity: Equatable, Sendable {
	private let buffer: ObjectIdentifier
	private let pts: TimeInterval
	private let duration: TimeInterval

	init(_ frame: MediaVideoFrame) {
		buffer = ObjectIdentifier(frame.pixelBuffer)
		pts = frame.pts
		duration = frame.duration
	}
}

struct VideoEnhancementDeadlines: Sendable {
	let original: ContinuousClock.Instant
	let midpoint: ContinuousClock.Instant?

	func workDeadline(upscaling: Bool) -> ContinuousClock.Instant {
		upscaling ? original : midpoint ?? original
	}
}

/// Per-job cancellation token, so the renderer can abort a background job (including `VNRequest.cancel()`) immediately.
final class VideoEnhancementJobCancellationToken: Sendable {
	private struct State: Sendable {
		var isCancelled = false
		var handlers: [@Sendable () -> Void] = []
	}

	private let state = OSAllocatedUnfairLock(initialState: State())

	var isCancelled: Bool {
		state.withLock { $0.isCancelled }
	}

	func cancel() {
		let handlersToInvoke: [@Sendable () -> Void] = state.withLock { current in
			guard !current.isCancelled else { return [] }
			current.isCancelled = true
			let extracted = current.handlers
			current.handlers.removeAll()
			return extracted
		}
		for handler in handlersToInvoke {
			handler()
		}
	}

	func onCancel(_ handler: @escaping @Sendable () -> Void) {
		let alreadyCancelled = state.withLock { current -> Bool in
			if current.isCancelled {
				return true
			}
			current.handlers.append(handler)
			return false
		}
		if alreadyCancelled {
			handler()
		}
	}
}

/// Breaks deadline spirals by showing raw frames briefly until the presentation runway refills.
struct EnhancementRunwayRecoveryState: Equatable, Sendable {
	static let maxTargetRecoveryDelay: TimeInterval = 0.120
	static let minTargetRecoveryDelay: TimeInterval = 0.055
	static let maxBypassedFramesWhenIdle = 6

	private(set) var isRecovering = false
	private(set) var bypassedFramesInRecovery = 0

	static func targetRecoveryDelay(
		preferredLeadSeconds: TimeInterval,
		playbackRate: Double
	) -> TimeInterval {
		let safeRate = (playbackRate.isFinite && playbackRate > 0) ? playbackRate : 1.0
		let safeLead = preferredLeadSeconds.isFinite ? preferredLeadSeconds : VideoEnhancementPoolLimits.defaultLead
		let maxWallLead = max(0.08, safeLead) / max(1.0, safeRate)
		return min(maxTargetRecoveryDelay, max(minTargetRecoveryDelay, maxWallLead * 0.55))
	}

	static func lowWaterEntryDelay(
		preferredLeadSeconds: TimeInterval,
		playbackRate: Double
	) -> TimeInterval {
		let target = targetRecoveryDelay(
			preferredLeadSeconds: preferredLeadSeconds,
			playbackRate: playbackRate
		)
		return min(0.042, target * 0.55)
	}

	mutating func noteDeadlineExpired(forceInterpolation: Bool) {
		guard !forceInterpolation else {
			reset()
			return
		}
		isRecovering = true
		bypassedFramesInRecovery = 0
	}

	mutating func reset() {
		isRecovering = false
		bypassedFramesInRecovery = 0
	}

	mutating func shouldBypassFrameToRefillRunway(
		midpointDelay: TimeInterval?,
		resolvedBackend: VideoFrameInterpolationBackend,
		canUpscale: Bool,
		forceInterpolation: Bool,
		isWorkerBusy: Bool,
		preferredLeadSeconds: TimeInterval,
		playbackRate: Double
	) -> Bool {
		if forceInterpolation {
			reset()
			return false
		}
		_ = canUpscale
		let target = Self.targetRecoveryDelay(
			preferredLeadSeconds: preferredLeadSeconds,
			playbackRate: playbackRate
		)
		let lowWater = Self.lowWaterEntryDelay(
			preferredLeadSeconds: preferredLeadSeconds,
			playbackRate: playbackRate
		)

		if !isRecovering {
			if let delay = midpointDelay,
			   resolvedBackend == .visionOpticalFlow,
			   delay < lowWater {
				isRecovering = true
				bypassedFramesInRecovery = 0
			}
		}

		guard isRecovering else { return false }

		let delay = midpointDelay ?? 0
		if delay >= target {
			reset()
			return false
		}
		if !isWorkerBusy,
		   bypassedFramesInRecovery >= Self.maxBypassedFramesWhenIdle,
		   delay >= 0.025 {
			reset()
			return false
		}

		bypassedFramesInRecovery += 1
		return true
	}
}

struct VideoEnhancementSuperResolutionPlan: Equatable, Sendable {
	let scaleCap: Float
	let targetDimensions: VideoSuperResolutionDimensions?
}

/// Admission snapshot for a `(previous, current)` pair: guardrails, SR sizing and interpolation plan.
struct VideoEnhancementAdmission: Sendable {
	let configuration: VideoEnhancementConfiguration
	let superResolution: VideoEnhancementSuperResolutionPlan?
	let superResolutionBypassReason: String?
	let interpolationPlan: VideoFrameInterpolationPlan?
	let interpolationBypassReason: String?
	let activeOriginalDuration: TimeInterval?

	var canUpscale: Bool { superResolution != nil }
	var hasInterpolationPhases: Bool { interpolationPlan.map { !$0.phases.isEmpty } ?? false }
}

enum VideoEnhancementAdmissionOutcome: Sendable {
	case eligible(VideoEnhancementAdmission)
	case ineligible(bypassReason: String?, activeOriginalDuration: TimeInterval?)
}

struct VideoFrameEnhancementResult: Sendable {
	let midpoints: [PostProcessFrameBox]
	let enhancedOriginal: PostProcessFrameBox?
	let telemetry: VideoEnhancementTelemetry
	let interpolationBypassReason: String?
	let originalSuperResolutionBypassReason: String?
	let midpointsUpscaled: Bool
	let resolvedInterpolationBackend: VideoFrameInterpolationBackend?

	init(
		midpoints: [PostProcessFrameBox],
		enhancedOriginal: PostProcessFrameBox?,
		telemetry: VideoEnhancementTelemetry,
		interpolationBypassReason: String?,
		originalSuperResolutionBypassReason: String?,
		midpointsUpscaled: Bool = false,
		resolvedInterpolationBackend: VideoFrameInterpolationBackend? = nil
	) {
		self.midpoints = midpoints
		self.enhancedOriginal = enhancedOriginal
		self.telemetry = telemetry
		self.interpolationBypassReason = interpolationBypassReason
		self.originalSuperResolutionBypassReason = originalSuperResolutionBypassReason
		self.midpointsUpscaled = midpointsUpscaled
		self.resolvedInterpolationBackend = resolvedInterpolationBackend
	}
}

enum VideoFrameEnhancementUpdate: Sendable {
	case midpointReady([PostProcessFrameBox])
	case finished(VideoFrameEnhancementResult)
}

/// Measures the real frame cadence from PTS deltas, so misdeclared durations and timescale jitter never drive interpolation.
/// A fixed 16-entry ring caches the median, keeping per-frame reads allocation-free.
struct VideoFrameCadenceEstimator: Sendable {
	private static let maxSamples = 16
	private static let minimumDelta: TimeInterval = 1.0 / 240.0
	private static let maximumDelta: TimeInterval = 0.25

	private typealias SampleRing = (
		TimeInterval, TimeInterval, TimeInterval, TimeInterval,
		TimeInterval, TimeInterval, TimeInterval, TimeInterval,
		TimeInterval, TimeInterval, TimeInterval, TimeInterval,
		TimeInterval, TimeInterval, TimeInterval, TimeInterval
	)

	private var lastObservedPTS: TimeInterval?
	private var ring: SampleRing = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
	private var writeIndex = 0
	private(set) var sampleCount = 0
	private(set) var medianInterval: TimeInterval?
	/// Constant frame rate when the interquartile spread is within 8% of the median. True before four deltas exist, so CFR
	/// streams can take the dyadic path right away.
	private(set) var isConstantRate = true

	mutating func reset() {
		lastObservedPTS = nil
		clearSamples()
	}

	mutating func observe(pts: TimeInterval) {
		guard pts.isFinite else { return }
		if lastObservedPTS == pts { return }
		defer { lastObservedPTS = pts }
		guard let previous = lastObservedPTS else { return }
		let delta = pts - previous
		guard delta.isFinite, delta >= Self.minimumDelta, delta <= Self.maximumDelta else {
			if delta < 0 || delta > 0.5 {
				clearSamples()
			}
			return
		}
		let slot = writeIndex
		withUnsafeMutableBytes(of: &ring) { raw in
			let buffer = raw.bindMemory(to: TimeInterval.self)
			buffer[slot] = delta
		}
		writeIndex = (slot + 1) & 15
		if sampleCount < Self.maxSamples {
			sampleCount += 1
		}
		recomputeStats()
	}

	func estimatedInterval(fallbackDuration: TimeInterval) -> TimeInterval? {
		if let median = medianInterval {
			return median
		}
		guard fallbackDuration.isFinite, fallbackDuration > 0 else { return nil }
		return fallbackDuration
	}

	private mutating func clearSamples() {
		writeIndex = 0
		sampleCount = 0
		medianInterval = nil
		isConstantRate = true
	}

	private mutating func recomputeStats() {
		let count = sampleCount
		guard count > 0 else {
			medianInterval = nil
			isConstantRate = true
			return
		}
		var sorted = ring
		let stats: (median: TimeInterval, constant: Bool) = withUnsafeMutableBytes(of: &sorted) { raw in
			let values = raw.bindMemory(to: TimeInterval.self)
			for i in 1..<count {
				let key = values[i]
				var j = i - 1
				while j >= 0 && values[j] > key {
					values[j + 1] = values[j]
					j -= 1
				}
				values[j + 1] = key
			}
			let mid = count / 2
			let median = count.isMultiple(of: 2)
				? (values[mid - 1] + values[mid]) * 0.5
				: values[mid]
			let constant: Bool
			if count >= 4, median > 0 {
				let q1 = values[count / 4]
				let q3 = values[(count * 3) / 4]
				constant = (q3 - q1) / median <= 0.08
			} else {
				constant = true
			}
			return (median, constant)
		}
		medianInterval = stats.median
		isConstantRate = stats.constant
	}
}

struct VideoFrameInterpolationTiming {
	static let tolerance: TimeInterval = 1e-9
	static let maximumDelta: TimeInterval = 0.25
	let delta: TimeInterval

	init?(
		previousPTS: TimeInterval,
		previousDuration: TimeInterval,
		current: MediaVideoFrame,
		expectedInterval: TimeInterval? = nil
	) {
		guard current.pts.isFinite, previousPTS.isFinite else { return nil }
		let validPrevDuration = (previousDuration.isFinite && previousDuration > 0) ? previousDuration : nil
		let validCurrentDuration = (current.duration.isFinite && current.duration > 0) ? current.duration : nil
		let validExpected = expectedInterval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
		guard let referenceInterval = [validPrevDuration, validExpected, validCurrentDuration]
			.compactMap({ $0 })
			.max() else {
			return nil
		}
		let delta = current.pts - previousPTS
		let midpointPTS = previousPTS + delta * 0.5
		// Allow normal VFR swings and misdeclared durations while still rejecting real multi-frame gaps.
		let allowedDelta = min(Self.maximumDelta, max(referenceInterval * 1.75, 0.055))
		guard delta.isFinite, delta > 0, delta <= allowedDelta + Self.tolerance,
			  midpointPTS > previousPTS, midpointPTS < current.pts else { return nil }
		self.delta = delta
	}

	static func sourceFPS(_ frame: MediaVideoFrame) -> Double? {
		guard frame.pts.isFinite, frame.duration.isFinite, frame.duration > 0 else { return nil }
		let fps = 1 / frame.duration
		return fps.isFinite ? fps : nil
	}
}

enum VideoInterpolationPlanOutcome: Sendable {
	case plan(VideoFrameInterpolationPlan)
	case bypass(String)
}

struct VideoFrameInterpolationPlan: Sendable {
	static let maximumMultiplier = 5
	static let maximumPhasesPerPair = 6
	/// Multipliers for arbitrary-phase backends (VideoToolbox frame rate conversion on iOS 26, Vision before that).
	static let fullMultipliers = [5, 4, 3, 2]
	/// Dyadic multipliers for low-latency VideoToolbox interpolation: 2x `[0.5]` and 4x `[0.25, 0.5, 0.75]`.
	static let dyadicMultipliers = [4, 2]
	/// Tolerance for treating a stream as already at the target rate (59.4 fps counts as 60).
	static let targetReachedTolerance: Double = 1.015
	/// Tolerance for the exact integer path, which keeps every original frame (29.97 to 60, 23.976 to 48).
	static let exactIntegerTolerance: Double = 0.012
	/// Extra headroom so slightly fast or VFR streams stay on the low-latency dyadic path instead of switching multipliers.
	static let dyadicHeadroom: Double = 1.10

	let phases: [Float]
	let pts: [TimeInterval]
	let sourceInterval: TimeInterval
	/// True only for exact uniform dyadic plans (`[0.5]` / `[0.25, 0.5, 0.75]`), eligible for LLFI.
	let allowsLowLatency: Bool
	/// Whether the renderer should also present `current` after the synthesized frames.
	let emitsOriginal: Bool
	let outputFrameDuration: TimeInterval
	/// Next CFR grid timestamp to commit once this frame pair is admitted; `nil` in integer mode.
	let nextGridPTS: TimeInterval?
	let targetOutputFPS: Double

	/// Whether the backend accepts arbitrary phases. VideoToolbox low-latency is dyadic only; Vision accepts any phase.
	static var supportsArbitraryPhases: Bool {
		#if targetEnvironment(simulator)
		return false
		#else
		if #available(iOS 26.0, *) {
			return false
		}
		return true
		#endif
	}

	/// VideoToolbox is dyadic only (2x, 4x); Vision supports arbitrary phases (2x to 5x and CFR resampling).
	static func supportsArbitraryPhases(
		for backend: VideoFrameInterpolationBackend,
		vtSupported: Bool = VideoEnhancementCapabilities.supportsVideoToolboxFrameInterpolation
	) -> Bool {
		backend.supportsArbitraryPhases(vtSupported: vtSupported)
	}

	static var defaultMultipliers: [Int] {
		supportsArbitraryPhases ? fullMultipliers : dyadicMultipliers
	}

	static func normalizedPlaybackRate(_ playbackRate: Double) -> Double {
		(playbackRate.isFinite && playbackRate > 0) ? playbackRate : 1.0
	}

	/// Whether this cadence can be interpolated at `rate` and `playbackRate`; returns a bypass reason only when it cannot.
	static func streamEligibilityBypassReason(
		sourceInterval: TimeInterval,
		rate: VideoInterpolationRate,
		playbackRate: Double = 1.0,
		supportsArbitraryPhases: Bool = Self.supportsArbitraryPhases
	) -> String? {
		guard sourceInterval.isFinite, sourceInterval > 0 else { return "Frame timing invalid" }
		guard let targetFPS = rate.targetFPS else { return nil }
		let speed = normalizedPlaybackRate(playbackRate)
		let wallCadence = sourceInterval / speed
		let targetPeriod = 1.0 / Double(targetFPS)
		if wallCadence <= targetPeriod * targetReachedTolerance {
			return "Target frame rate reached"
		}
		if !supportsArbitraryPhases,
		   bestMultiplier(forInterval: wallCadence, rate: rate, allowedMultipliers: dyadicMultipliers) == nil {
			return "Interpolation ratio unsupported"
		}
		return nil
	}

	static func bestMultiplier(
		forInterval interval: TimeInterval,
		rate: VideoInterpolationRate,
		allowedMultipliers: [Int] = Self.defaultMultipliers
	) -> Int? {
		guard interval.isFinite, interval > 0 else { return nil }
		guard let targetFPS = rate.targetFPS else { return 2 }
		let cap = Double(targetFPS)
		let effectiveInterval = interval * dyadicHeadroom + VideoFrameInterpolationTiming.tolerance
		return allowedMultipliers
			.filter { $0 >= 2 && $0 <= maximumMultiplier }
			.sorted(by: >)
			.first { effectiveInterval >= Double($0) / cap }
	}

	static func plan(
		previousPTS: TimeInterval,
		currentPTS: TimeInterval,
		interval: TimeInterval,
		cadenceInterval: TimeInterval? = nil,
		isCadenceStable: Bool = true,
		gridNextPTS: TimeInterval? = nil,
		rate: VideoInterpolationRate,
		playbackRate: Double = 1.0,
		supportsArbitraryPhases: Bool = Self.supportsArbitraryPhases
	) -> VideoInterpolationPlanOutcome {
		guard interval.isFinite, interval > 0, previousPTS.isFinite, currentPTS.isFinite,
			  currentPTS > previousPTS else {
			return .bypass("Frame timing gap")
		}
		let speed = normalizedPlaybackRate(playbackRate)
		guard let targetFPS = rate.targetFPS else {
			return makeIntegerPlan(
				previousPTS: previousPTS,
				currentPTS: currentPTS,
				interval: interval,
				cadenceInterval: cadenceInterval,
				playbackRate: speed,
				multiplier: 2
			)
		}
		let cap = Double(targetFPS)
		let targetPeriod = 1.0 / cap
		let effectiveCadence = (cadenceInterval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }) ?? interval
		let wallCadence = effectiveCadence / speed
		if wallCadence <= targetPeriod * targetReachedTolerance {
			return .bypass("Target frame rate reached")
		}

		let allowedMultipliers = supportsArbitraryPhases ? fullMultipliers : dyadicMultipliers
		let ratio = cap * wallCadence
		if gridNextPTS == nil, isCadenceStable,
		   let exactMultiplier = allowedMultipliers.first(where: { multiplier in
			   let target = Double(multiplier)
			   return abs(ratio - target) / target <= exactIntegerTolerance
		   }) {
			return makeIntegerPlan(
				previousPTS: previousPTS,
				currentPTS: currentPTS,
				interval: interval,
				cadenceInterval: effectiveCadence,
				playbackRate: speed,
				multiplier: exactMultiplier
			)
		}

		guard supportsArbitraryPhases else {
			if let multiplier = bestMultiplier(
				forInterval: wallCadence, rate: rate, allowedMultipliers: dyadicMultipliers
			) {
				return makeIntegerPlan(
					previousPTS: previousPTS,
					currentPTS: currentPTS,
					interval: interval,
					cadenceInterval: effectiveCadence,
					playbackRate: speed,
					multiplier: multiplier
				)
			}
			return .bypass("Interpolation ratio unsupported")
		}

		// Convert wall-clock target period into media time so display cadence hits `cap` fps at any playback speed.
		let mediaTargetPeriod = targetPeriod * speed
		return makeCFRGridPlan(
			previousPTS: previousPTS,
			currentPTS: currentPTS,
			interval: interval,
			targetPeriod: mediaTargetPeriod,
			targetFPS: cap,
			gridNextPTS: gridNextPTS
		)
	}

	private static func makeIntegerPlan(
		previousPTS: TimeInterval,
		currentPTS: TimeInterval,
		interval: TimeInterval,
		cadenceInterval: TimeInterval? = nil,
		playbackRate: Double = 1.0,
		multiplier: Int
	) -> VideoInterpolationPlanOutcome {
		let phases = (1..<multiplier).map { Float($0) / Float(multiplier) }
		let pts = phases.map { previousPTS + interval * Double($0) }
		var lastPTS = previousPTS
		for point in pts {
			guard point > lastPTS, point < currentPTS else { return .bypass("Frame timing gap") }
			lastPTS = point
		}
		let fpsInterval = (cadenceInterval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }) ?? interval
		let speed = normalizedPlaybackRate(playbackRate)
		return .plan(VideoFrameInterpolationPlan(
			phases: phases,
			pts: pts,
			sourceInterval: interval,
			allowsLowLatency: multiplier == 2 || multiplier == 4,
			emitsOriginal: true,
			outputFrameDuration: interval / Double(multiplier),
			nextGridPTS: nil,
			targetOutputFPS: (Double(multiplier) / fpsInterval) * speed
		))
	}

	private static func makeCFRGridPlan(
		previousPTS: TimeInterval,
		currentPTS: TimeInterval,
		interval: TimeInterval,
		targetPeriod: TimeInterval,
		targetFPS: Double,
		gridNextPTS: TimeInterval?
	) -> VideoInterpolationPlanOutcome {
		// snapEpsilon depends only on targetPeriod, so adjacent VFR pairs share the same threshold and never drop a grid tick.
		let snapEpsilon = max(0.001, targetPeriod * 0.12)
		var tick: TimeInterval
		if let anchor = gridNextPTS,
		   anchor.isFinite,
		   anchor > previousPTS - snapEpsilon,
		   anchor <= currentPTS + targetPeriod + snapEpsilon {
			tick = anchor
		} else {
			tick = previousPTS + targetPeriod
		}
		while tick <= previousPTS + snapEpsilon {
			tick += targetPeriod
		}

		var phases: [Float] = []
		var pts: [TimeInterval] = []
		var emitsOriginal = false
		var lastPTS = previousPTS

		while tick <= currentPTS + snapEpsilon {
			if tick >= currentPTS - snapEpsilon {
				emitsOriginal = true
				tick += targetPeriod
				break
			}
			let phase = Float((tick - previousPTS) / interval)
			if phase > 0.001, phase < 0.999, tick > lastPTS, tick < currentPTS {
				phases.append(phase)
				pts.append(tick)
				lastPTS = tick
			}
			tick += targetPeriod
			if phases.count >= maximumPhasesPerPair {
				emitsOriginal = true
				tick = currentPTS + targetPeriod
				break
			}
		}

		return .plan(VideoFrameInterpolationPlan(
			phases: phases,
			pts: pts,
			sourceInterval: interval,
			allowsLowLatency: false,
			emitsOriginal: emitsOriginal,
			outputFrameDuration: targetPeriod,
			nextGridPTS: tick,
			targetOutputFPS: targetFPS
		))
	}

	init?(
		previousPTS: TimeInterval,
		currentPTS: TimeInterval,
		interval: TimeInterval,
		rate: VideoInterpolationRate,
		supportsArbitraryPhases: Bool = Self.supportsArbitraryPhases
	) {
		switch Self.plan(
			previousPTS: previousPTS,
			currentPTS: currentPTS,
			interval: interval,
			rate: rate,
			supportsArbitraryPhases: supportsArbitraryPhases
		) {
		case let .plan(resolved):
			self = resolved
		case .bypass:
			return nil
		}
	}

	private init(
		phases: [Float],
		pts: [TimeInterval],
		sourceInterval: TimeInterval,
		allowsLowLatency: Bool,
		emitsOriginal: Bool,
		outputFrameDuration: TimeInterval,
		nextGridPTS: TimeInterval?,
		targetOutputFPS: Double
	) {
		self.phases = phases
		self.pts = pts
		self.sourceInterval = sourceInterval
		self.allowsLowLatency = allowsLowLatency
		self.emitsOriginal = emitsOriginal
		self.outputFrameDuration = outputFrameDuration
		self.nextGridPTS = nextGridPTS
		self.targetOutputFPS = targetOutputFPS
	}

	var sourceFPS: Double { 1 / sourceInterval }
	var isCFRResampling: Bool { nextGridPTS != nil }

	func makeFrames(buffers: [CVPixelBuffer]) -> [MediaVideoFrame] {
		precondition(buffers.count == pts.count)
		return zip(pts, buffers).map { MediaVideoFrame(pts: $0, duration: outputFrameDuration, pixelBuffer: $1) }
	}

	static func outputPoolLimit(phaseCount: Int) -> Int {
		VideoEnhancementPoolLimits.interpolationFrames(phaseCount: phaseCount)
	}

	/// Builds a stand-in plan from the first frame to prewarm the session. The synthetic pair sits at `(pts - interval, pts)`
	/// so low-latency VideoToolbox sessions stay monotonic for the first real pair.
	static func prewarmPlan(
		for frame: MediaVideoFrame,
		cadenceInterval: TimeInterval? = nil,
		rate: VideoInterpolationRate,
		playbackRate: Double = 1.0,
		supportsArbitraryPhases: Bool = Self.supportsArbitraryPhases
	) -> (previousPTS: TimeInterval, currentPTS: TimeInterval, plan: VideoFrameInterpolationPlan)? {
		let rawInterval = (cadenceInterval.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
			?? (frame.duration.isFinite && frame.duration > 0 ? frame.duration : nil)
		guard let interval = rawInterval,
			  interval >= 1.0 / 240.0,
			  interval <= VideoFrameInterpolationTiming.maximumDelta,
			  frame.pts.isFinite else {
			return nil
		}
		let safePTS = max(0, frame.pts)
		let previousPTS: TimeInterval
		let currentPTS: TimeInterval
		if safePTS >= interval {
			previousPTS = safePTS - interval
			currentPTS = safePTS
		} else {
			previousPTS = safePTS
			currentPTS = safePTS + interval
		}
		switch Self.plan(
			previousPTS: previousPTS,
			currentPTS: currentPTS,
			interval: interval,
			cadenceInterval: interval,
			isCadenceStable: true,
			gridNextPTS: nil,
			rate: rate,
			playbackRate: playbackRate,
			supportsArbitraryPhases: supportsArbitraryPhases
		) {
		case let .plan(resolved) where !resolved.phases.isEmpty:
			return (previousPTS, currentPTS, resolved)
		default:
			return nil
		}
	}
}
