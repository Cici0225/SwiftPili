import CoreImage
import Observation
import Photos
import UIKit

enum PlayerMirrorPersistence: String, CaseIterable, Sendable {
	case perVideo
	case remember

	static let defaultsKey = "player_mirror_persistence"
	static let rememberedStateKey = "player_mirror_enabled"

	var localizedTitle: String {
		switch self {
		case .perVideo: String(localized: "Current Video Only")
		case .remember: String(localized: "Remember Across Videos")
		}
	}

	static func load(from defaults: UserDefaults = .standard) -> Self {
		defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .perVideo
	}
}

struct PlayerABLoop: Equatable, Sendable {
	static let minimumLength: TimeInterval = 0.5

	let start: TimeInterval
	var end: TimeInterval?

	var isComplete: Bool { end != nil }

	func contains(_ time: TimeInterval) -> Bool {
		guard let end else { return false }
		return time >= start && time < end
	}
}

/// Session-scoped practice tools: mirrored video, A-B looping and still capture.
@MainActor
@Observable
final class PlayerPracticeController {
	enum LoopStep: Equatable {
		case setStart, setEnd, clear
	}

	private(set) var isMirrored: Bool
	private(set) var loop: PlayerABLoop?
	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored var loopTask: Task<Void, Never>?
	@ObservationIgnored private(set) var loopRevision: UInt64 = 0

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		isMirrored = PlayerMirrorPersistence.load(from: defaults) == .remember
			&& defaults.bool(forKey: PlayerMirrorPersistence.rememberedStateKey)
	}

	var nextLoopStep: LoopStep {
		guard let loop else { return .setStart }
		return loop.isComplete ? .clear : .setEnd
	}

	func setMirrored(_ mirrored: Bool) {
		guard isMirrored != mirrored else { return }
		isMirrored = mirrored
		if PlayerMirrorPersistence.load(from: defaults) == .remember {
			defaults.set(mirrored, forKey: PlayerMirrorPersistence.rememberedStateKey)
		}
	}

	/// Advances A -> B -> clear. Returns false when B would produce a loop shorter than the minimum.
	@discardableResult
	func advanceLoop(at time: TimeInterval, duration: TimeInterval) -> Bool {
		let upperBound = duration.isFinite && duration > 0 ? duration : .greatestFiniteMagnitude
		let clamped = min(max(0, time.isFinite ? time : 0), upperBound)
		switch nextLoopStep {
		case .setStart:
			replaceLoop(PlayerABLoop(start: clamped))
		case .setEnd:
			guard let start = loop?.start else { return false }
			let lower = min(start, clamped)
			let upper = max(start, clamped)
			guard upper - lower >= PlayerABLoop.minimumLength else { return false }
			replaceLoop(PlayerABLoop(start: lower, end: upper))
		case .clear:
			replaceLoop(nil)
		}
		return true
	}

	func clearLoop() {
		replaceLoop(nil)
	}

	func suppressesAutoSkip(at time: TimeInterval) -> Bool {
		loop?.contains(time) == true
	}

	func resetForNewMedia() {
		replaceLoop(nil)
		if PlayerMirrorPersistence.load(from: defaults) == .perVideo { isMirrored = false }
	}

	private func replaceLoop(_ next: PlayerABLoop?) {
		loopTask?.cancel()
		loopTask = nil
		loopRevision &+= 1
		if loop != next { loop = next }
	}
}

enum PlayerStillFrameCapture {
	private static let context = CIContext(options: [.cacheIntermediates: false])

	nonisolated static func image(from pixelBuffer: CVPixelBuffer, mirrored: Bool) -> CGImage? {
		var image = CIImage(cvPixelBuffer: pixelBuffer)
		if mirrored { image = image.oriented(.upMirrored) }
		return context.createCGImage(
			image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
		)
	}

	nonisolated static func mirrored(_ image: CGImage) -> CGImage? {
		context.createCGImage(CIImage(cgImage: image).oriented(.upMirrored), from: CGRect(
			x: 0, y: 0, width: image.width, height: image.height
		))
	}

	nonisolated static func saveToPhotoLibrary(_ image: CGImage) async throws {
		let data = UIImage(cgImage: image).pngData()
		guard let data else { throw CocoaError(.fileWriteUnknown) }
		try await PHPhotoLibrary.shared().performChanges {
			PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
		}
	}
}
