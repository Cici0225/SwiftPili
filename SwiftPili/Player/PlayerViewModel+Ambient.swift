import AVFoundation
import CoreImage
import Foundation
import UIKit

@MainActor
final class AmbientLiveFrameBroadcaster {
	static let shared = AmbientLiveFrameBroadcaster()

	private struct WeakSink {
		weak var view: AmbientLiveLayerHostView?
	}

	private nonisolated static let processingQueue = DispatchQueue(label: "ambient.live.blur", qos: .utility)
	private var generation: UInt64 = 0
	private(set) var currentFrame: CGImage?
	private var sinks: [ObjectIdentifier: WeakSink] = [:]
	private(set) var isProcessingSample = false
	private(set) var waitingForSeekFrame = false

	var hasVisibleSink: Bool {
		var dead: [ObjectIdentifier] = []
		var visible = false
		for (id, entry) in sinks {
			if let view = entry.view {
				if view.window != nil && !view.isHidden && view.alpha > 0.01 {
					visible = true
				}
			} else {
				dead.append(id)
			}
		}
		for id in dead { sinks.removeValue(forKey: id) }
		return visible
	}

	func register(_ view: AmbientLiveLayerHostView) {
		sinks[ObjectIdentifier(view)] = WeakSink(view: view)
		view.apply(frame: currentFrame, animated: false)
		guard currentFrame == nil || waitingForSeekFrame, !isProcessingSample else { return }
		// The loaded event can precede mounting. Retry after the current layout transaction.
		Task { @MainActor [weak self, weak view] in
			guard let self, view?.window != nil, currentFrame == nil || waitingForSeekFrame, !isProcessingSample else { return }
			PlayerViewModel.existingShared?.sampleAmbientLiveFrameIfNeeded(at: CACurrentMediaTime(), force: true)
		}
	}

	func unregister(_ view: AmbientLiveLayerHostView) {
		sinks.removeValue(forKey: ObjectIdentifier(view))
	}

	func clear() {
		generation &+= 1
		currentFrame = nil
		waitingForSeekFrame = false
		isProcessingSample = false
		broadcast(nil, animated: false)
	}

	func beginSeekRefresh() {
		// Leave the old colors on screen until a sample from the new position arrives.
		generation &+= 1
		isProcessingSample = false
		waitingForSeekFrame = true
	}

	enum Input: Sendable {
		case pixelBuffer(DisplayedFrameCaptureSource)
		case image(CGImage)

		nonisolated var image: CIImage {
			switch self {
			case .pixelBuffer(let source): CIImage(cvPixelBuffer: source.pixelBuffer)
			case .image(let pixels): CIImage(cgImage: pixels)
			}
		}
	}

	func submit(_ input: Input) {
		guard !isProcessingSample else { return }
		isProcessingSample = true
		let expected = generation
		let previous = waitingForSeekFrame ? nil : currentFrame
		Self.processingQueue.async { [weak self] in
			let frame = Self.render(input, previous: previous)
			Task { @MainActor [weak self] in
				guard let self, expected == generation else { return }
				isProcessingSample = false
				guard let frame else { return }
				waitingForSeekFrame = false
				currentFrame = frame
				broadcast(frame, animated: true)
			}
		}
	}

	nonisolated static func render(_ input: Input, previous: CGImage?) -> CGImage? {
		let processor = AmbientImageProcessor(tile: nil, radius: PlayerAmbientPolicy.blurRadius)
		guard let frame = processor.render(input.image) else { return nil }
		guard let previous, let context = CGContext(
			data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8,
			bytesPerRow: frame.width * 4,
			space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else { return frame }
		let rect = CGRect(origin: .zero, size: PlayerAmbientPolicy.analysisBox)
		context.draw(previous, in: rect)
		context.setAlpha(0.30)
		context.draw(frame, in: rect)
		return context.makeImage() ?? frame
	}

	private func broadcast(_ frame: CGImage?, animated: Bool) {
		var dead: [ObjectIdentifier] = []
		for (id, entry) in sinks {
			if let view = entry.view {
				view.apply(frame: frame, animated: animated)
			} else {
				dead.append(id)
			}
		}
		for id in dead { sinks.removeValue(forKey: id) }
	}
}

extension PlayerViewModel {

	private func projectedAmbientSource(at time: TimeInterval) -> PlayerAmbientSource? {
		let timelineBelongsToCurrentOwner = ambientStoryboardOwnerLease.map {
			$0.matches(
				currentOwner: ownerKey,
				currentGeneration: ownerLeaseGeneration
			)
		} == true && ambientStoryboardContent == ambientStoryboardRequest?.content
		let chapterOrCover = timelineBelongsToCurrentOwner ? PlayerAmbientPolicy.sourceURL(
			at: time,
			storyboard: ambientStoryboard,
			fallback: ambientCoverURL
		) : ambientCoverURL
		if let content = ambientStoryboardRequest?.content,
		   let artwork = ambientStoryboardLoader.artwork(at: time, matching: content) {
			return PlayerAmbientSource(artwork: artwork, fallbackCover: chapterOrCover)
		}
		return chapterOrCover.map {
			PlayerAmbientSource(artwork: PlayerAmbientArtwork(url: $0), fallbackCover: ambientCoverURL)
		}
	}

	func isAmbientVideoLoaded(for ownerLease: PlayerOwnerLease) -> Bool {
		isCurrentOwner(ownerLease) && ambientVideoLoadedOwner == ownerLease
	}

	func markAmbientVideoLoaded() {
		guard let lease = currentOwnerLease, !terminalOpenFailure else { return }
		guard ambientVideoLoadedOwner != lease else { return }
		ambientVideoLoadedOwner = lease
		reconcileAmbientStoryboard()
		refreshAmbientSelection()
		sampleAmbientLiveFrameIfNeeded(at: CACurrentMediaTime(), force: true)
	}

	func admitsAmbientStoryboardContent(_ request: PlayerAmbientStoryboardLoader.Request) -> Bool {
		ambientModeEnabled && mode == .vod && currentURL?.isFileURL != true
			&& ambientVideoLoadedOwner == request.content.owner
			&& ambientStoryboardRequest == request && request.loadGeneration == loadGeneration
			&& request.content.aid == currentAid && request.content.cid == currentCid
			&& isCurrentOwner(request.content.owner)
	}

	func admitsAmbientStoryboard(_ request: PlayerAmbientStoryboardLoader.Request) -> Bool {
		let info = ProcessInfo.processInfo
		guard !info.isLowPowerModeEnabled,
			  info.thermalState != .serious, info.thermalState != .critical else { return false }
		// Live pixel-buffer sampling sits above storyboard artwork; skip duplicate sprite fetches and blurs.
		if AmbientLiveFrameBroadcaster.shared.currentFrame != nil
			|| backend.currentAmbientPixelBufferSource() != nil {
			return false
		}
		return admitsAmbientStoryboardContent(request)
			&& UIApplication.shared.applicationState == .active
			&& ambientSystemSurfaceAllowsWork
	}

	func reconcileAmbientStoryboard(allowWork: Bool = true) {
		let request = ambientStoryboardRequest
		let access = ExperimentalSettingsPolicy.captureAccess(.ambient)
		let eligible = allowWork && access != nil && request.map({ admitsAmbientStoryboard($0) }) == true
		ambientStoryboardLoader.reconcile(
			request: request, access: access, eligible: eligible,
			isCurrent: { [weak self] in
				guard let self, let request else { return false }
				return self.admitsAmbientStoryboard(request)
			},
			didPublish: { [weak self] in self?.refreshAmbientSelection() }
		)
		refreshAmbientSelection()
	}

	func refreshAmbientSelection() {
		guard ambientStoryboardLoader.isEligible, let request = ambientStoryboardRequest,
			  admitsAmbientStoryboard(request) else { return }
		if ambientSelectionContent != request.content {
			ambientSelectionContent = request.content
			ambientSelectionSource = ambientCoverURL.map {
				PlayerAmbientSource(artwork: PlayerAmbientArtwork(url: $0), fallbackCover: ambientCoverURL)
			}
		}
		guard !isSeekInFlight, pendingSeekTarget == nil, resumeAtTime == nil else { return }
		let time = settledSeekDisplayTime ?? ambientSelectionMediaTime ?? mediaTime
		let source = projectedAmbientSource(at: time)
		if ambientSelectionSource != source { ambientSelectionSource = source }
	}

	func retireAmbientSelection(keepingArtwork: Bool = false) {
		guard !keepingArtwork else { return }
		ambientVideoLoadedOwner = nil
		ambientSelectionContent = nil
		ambientSelectionSource = nil
		if ambientLiveImage != nil { ambientLiveImage = nil }
		AmbientLiveFrameBroadcaster.shared.clear()
		lastAmbientLiveSampleWall = 0
		ambientStoryboard = []
		ambientStoryboardOwnerLease = nil
		ambientStoryboardLoadGeneration = nil
		ambientStoryboardContent = nil
		ambientSelectionMediaTime = nil
	}

	func sampleAmbientLiveFrameIfNeeded(at now: TimeInterval, force: Bool = false, afterSeek: Bool = false) {
		DuoAdaptiveStatusBarController.shared.sampleIfNeeded(player: self, at: now, force: force || afterSeek)
		guard ambientModeEnabled, let lease = currentOwnerLease, ambientVideoLoadedOwner == lease else { return }
		let broadcaster = AmbientLiveFrameBroadcaster.shared
		if afterSeek { broadcaster.beginSeekRefresh() }
		let elapsed = now - lastAmbientLiveSampleWall
		let needsFrame = broadcaster.waitingForSeekFrame || (isPlaying && !isBuffering)
		guard force || (needsFrame && elapsed >= PlayerAmbientPolicy.sampleInterval),
			  !broadcaster.isProcessingSample,
			  !isSeekInFlight, pendingSeekTarget == nil, resumeAtTime == nil,
			  ExperimentalSettingsPolicy.isAllowed(.ambient),
			  UIApplication.shared.applicationState == .active,
			  ambientSystemSurfaceAllowsWork,
			  !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }

		let thermal = ProcessInfo.processInfo.thermalState
		guard thermal != .critical, force || thermal != .serious || elapsed >= 3.0,
			  broadcaster.hasVisibleSink else { return }
		if let source = backend.currentAmbientPixelBufferSource() {
			broadcaster.submit(.pixelBuffer(source))
		} else if let image = backend.currentAmbientSampleImage(targetSize: PlayerAmbientPolicy.analysisBox)?.cgImage {
			broadcaster.submit(.image(image))
		}
		// Bound retries on backends without a displayed buffer, including artwork-only playback.
		lastAmbientLiveSampleWall = now
	}

	func setAmbientCoverURL(_ url: String?, ownerLease: PlayerOwnerLease) {
		guard isCurrentOwner(ownerLease) else {
			PlayerLog.log(
				"[Ambient] stale cover ignored owner=\(ownerLease.owner) "
					+ "leaseGen=\(ownerLease.generation) "
					+ "currentGen=\(ownerLeaseGeneration)"
			)
			return
		}
		let normalized = url?.trimmingCharacters(in: .whitespacesAndNewlines)
		ambientCoverURL = normalized.flatMap { $0.isEmpty ? nil : $0 }
		ambientOwnerLease = ownerLease
		ambientStoryboardRequest = nil
		ambientStoryboardLoader.retire(keepingArtwork: false)
		retireAmbientSelection()
	}

	func setAmbientStoryboard(
		_ frames: [PlayerAmbientStoryboardFrame],
		ownerLease: PlayerOwnerLease,
		loadGeneration: Int
	) {
		guard isCurrentOwner(ownerLease), loadGeneration == self.loadGeneration else {
			PlayerLog.log(
				"[Ambient] stale storyboard ignored owner=\(ownerLease.owner) "
					+ "leaseGen=\(ownerLease.generation) "
					+ "loadGen=\(loadGeneration) currentLoadGen=\(self.loadGeneration)"
			)
			return
		}
		ambientStoryboard = frames
		ambientStoryboardOwnerLease = ownerLease
		ambientStoryboardLoadGeneration = loadGeneration
		if let aid = currentAid, let cid = currentCid {
			ambientStoryboardContent = .init(aid: aid, cid: cid, owner: ownerLease)
		} else {
			ambientStoryboardContent = nil
		}
		if !isSeekInFlight, pendingSeekTarget == nil, resumeAtTime == nil {
			ambientSelectionMediaTime = mediaTime
		}
		refreshAmbientSelection()
		if !frames.isEmpty {
			PlayerLog.log(
				"[Ambient] storyboard admitted frames=\(frames.count) "
					+ "owner=\(ownerLease.owner) loadGen=\(loadGeneration)"
			)
		}
	}
}

struct PlayerAmbientStoryboardFrame: Equatable, Sendable {
	static let maxAdmittedFrames = 48

	let from: TimeInterval
	let to: TimeInterval
	let url: String

	init?(from: TimeInterval, to: TimeInterval, url: String) {
		guard from.isFinite, from >= 0,
			  to.isFinite, to > from,
			  let normalizedURL = Self.normalizedURL(url)
		else { return nil }
		self.from = from
		self.to = to
		self.url = normalizedURL
	}

	init?(point: PlayerV2Info.ViewPoint) {
		guard let from = point.from,
			  let to = point.to,
			  let imgURL = point.imgURL else { return nil }
		self.init(from: from, to: to, url: imgURL)
	}

	static func normalizedURL(_ rawURL: String) -> String? {
		let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return nil }
		let candidate = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
		guard let url = URL(string: candidate),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https" else { return nil }
		return candidate
	}

	static func admitted(
		_ points: [PlayerV2Info.ViewPoint]?,
		maxCount: Int = Self.maxAdmittedFrames
	) -> [Self] {
		guard maxCount > 0 else { return [] }
		return (points ?? [])
			.compactMap(Self.init(point:))
			.sorted {
				if $0.from != $1.from { return $0.from < $1.from }
				if $0.to != $1.to { return $0.to < $1.to }
				return $0.url < $1.url
			}
			.prefix(maxCount)
			.map { $0 }
	}
}
