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
    private nonisolated static let ciContext = CIContext(
        options: [.useSoftwareRenderer: false, .cacheIntermediates: false]
    )

    private var generation: UInt64 = 0
    private(set) var currentFrame: CGImage?
    private var sinks: [ObjectIdentifier: WeakSink] = [:]
    private var isProcessingSample = false

    private nonisolated(unsafe) static var accumulationContext: CGContext?
    private nonisolated(unsafe) static var accumulationSize: CGSize = .zero
    private nonisolated(unsafe) static var accumulationGeneration: UInt64 = 0
    private nonisolated(unsafe) static var hasAccumulation = false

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
    }

    func unregister(_ view: AmbientLiveLayerHostView) {
        sinks.removeValue(forKey: ObjectIdentifier(view))
    }

    func clear() {
        generation &+= 1
        currentFrame = nil
        isProcessingSample = false
        broadcast(nil, animated: false)
    }

    /// Single-pass off-MainActor downscale + blur + temporal EMA blend directly from a video CVPixelBuffer.
    func submitPixelBuffer(
        _ source: DisplayedFrameCaptureSource,
        targetSize: CGSize,
        blurRadius: CGFloat = 10.0
    ) {
        guard !isProcessingSample else { return }
        let targetRect = CGRect(origin: .zero, size: targetSize).integral
        let width = Int(targetRect.width)
        let height = Int(targetRect.height)
        guard width > 0, height > 0 else { return }
        isProcessingSample = true
        let expectedGeneration = generation
        Self.processingQueue.async {
            let output = Self.renderAmbientFrame(
                from: source.pixelBuffer,
                targetRect: targetRect,
                width: width,
                height: height,
                blurRadius: blurRadius,
                generation: expectedGeneration
            )
            Task { @MainActor in
                AmbientLiveFrameBroadcaster.shared.finishProcessing(output, generation: expectedGeneration)
            }
        }
    }

    private nonisolated static func renderAmbientFrame(
        from pixelBuffer: CVPixelBuffer,
        targetRect: CGRect,
        width: Int,
        height: Int,
        blurRadius: CGFloat,
        generation: UInt64
    ) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        let normalized = image.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )
        let scaleX = targetRect.width / extent.width
        let scaleY = targetRect.height / extent.height
        let processed = normalized
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .cropped(to: targetRect)
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.18])
            .cropped(to: targetRect)
        guard let rawCGImage = ciContext.createCGImage(processed, from: targetRect) else {
            return nil
        }
        if accumulationGeneration != generation || accumulationContext == nil || accumulationSize != targetRect.size {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            accumulationContext = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            accumulationSize = targetRect.size
            accumulationGeneration = generation
            hasAccumulation = false
        }
        guard let context = accumulationContext else { return rawCGImage }
        context.saveGState()
        context.setBlendMode(.normal)
        context.setAlpha(hasAccumulation ? 0.30 : 1.0)
        context.draw(rawCGImage, in: targetRect)
        context.restoreGState()
        hasAccumulation = true
        return context.makeImage() ?? rawCGImage
    }

    func submitSample(_ image: UIImage, blurRadius: CGFloat = 6.5) {
        guard !isProcessingSample, let cgImage = image.cgImage else { return }
        isProcessingSample = true
        let expectedGeneration = generation
        Self.processingQueue.async {
            let extent = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
            let input = CIImage(cgImage: cgImage).clampedToExtent()
            let blurred = input.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            let saturated = blurred.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.18])
            let cropped = saturated.cropped(to: extent)
            let output = Self.ciContext.createCGImage(cropped, from: extent)
            Task { @MainActor in
                AmbientLiveFrameBroadcaster.shared.finishProcessing(output, generation: expectedGeneration)
            }
        }
    }

    private func finishProcessing(_ frame: CGImage?, generation expected: UInt64) {
        isProcessingSample = false
        guard let frame else { return }
        publish(frame, generation: expected)
    }

    private func publish(_ frame: CGImage, generation expected: UInt64) {
        guard expected == generation else { return }
        currentFrame = frame
        broadcast(frame, animated: true)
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
        admitsAmbientStoryboardContent(request)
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

    func sampleAmbientLiveFrameIfNeeded(at now: TimeInterval, force: Bool = false) {
        guard ambientModeEnabled,
              force || (isPlaying && !isBuffering && now - lastAmbientLiveSampleWall >= 0.75),
              let lease = currentOwnerLease,
              ambientVideoLoadedOwner == lease,
              !isSeekInFlight,
              pendingSeekTarget == nil,
              resumeAtTime == nil,
              ExperimentalSettingsPolicy.isAllowed(.ambient),
              UIApplication.shared.applicationState == .active,
              ambientSystemSurfaceAllowsWork,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else {
            return
        }
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal != .critical else { return }
        if !force, thermal == .serious, now - lastAmbientLiveSampleWall < 1.25 {
            return
        }
        guard AmbientLiveFrameBroadcaster.shared.hasVisibleSink else {
            return
        }
        if let pixelSource = backend.currentAmbientPixelBufferSource() {
            lastAmbientLiveSampleWall = now
            AmbientLiveFrameBroadcaster.shared.submitPixelBuffer(
                pixelSource,
                targetSize: PlayerAmbientPolicy.analysisBox
            )
            return
        }
        guard let image = backend.currentAmbientSampleImage(targetSize: PlayerAmbientPolicy.analysisBox) else {
            return
        }
        lastAmbientLiveSampleWall = now
        AmbientLiveFrameBroadcaster.shared.submitSample(image)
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
