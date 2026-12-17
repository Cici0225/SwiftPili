import AVFoundation
import Observation
import Photos
import UIKit
import UniformTypeIdentifiers

// MARK: - GIF Creator Session State

@MainActor
@Observable
final class VideoGIFCreatorSession {
    static let maxTimelineWindow: TimeInterval = 30.0

    let source: VideoGIFSource
    let initialTime: TimeInterval
    let livePreviewController = GIFLivePreviewPlayerController()

    var resolvedAsset: ResolvedGIFAsset?
    var effectiveDuration: TimeInterval
    var videoNaturalSize: CGSize
    var timeRange: GIFTimeRange
    var windowStart: TimeInterval
    var cropRect: NormalizedCropRect = .full
    var qualityPreset: GIFQualityPreset = .standard

    var previewImage: UIImage?
    var filmstripImages: [UIImage] = []
    var activePreviewTime: TimeInterval
    var isLoadingStream = true
    var streamErrorMessage: String?

    var isGenerating = false
    var generationProgress: Double = 0
    var generationErrorMessage: String?
    var generatedResult: GeneratedGIFResult?

    var isSavingToPhotos = false
    var toastMessage: String?
    var toastIsError = false

    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var generationTask: Task<Void, Never>?
    @ObservationIgnored private var generationID: UUID?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init(
        source: VideoGIFSource,
        initialTime: TimeInterval,
        totalDuration: TimeInterval,
        initialPreviewImage: UIImage?
    ) {
        self.source = source
        self.initialTime = initialTime

        let safeDuration = (totalDuration.isFinite && totalDuration > 0) ? totalDuration : 30.0
        let initialRange = GIFTimeRange.initial(around: initialTime, totalDuration: safeDuration)
        let fallbackPreview = initialPreviewImage
            ?? PlayerViewModel.existingShared?.backend.currentAmbientSampleImage(
                targetSize: CGSize(width: 640, height: 360)
            )
        let fallbackSize = GIFStageLayoutMetrics.resolvedMediaSize(
            resolvedNaturalSize: nil,
            fallbackImageSize: fallbackPreview?.size
        )

        self.effectiveDuration = safeDuration
        self.videoNaturalSize = fallbackSize
        self.timeRange = initialRange
        self.windowStart = Self.centeredWindowStart(
            around: initialRange.start,
            totalDuration: safeDuration
        )
        self.previewImage = fallbackPreview
        self.activePreviewTime = initialRange.start
    }

    var naturalSize: CGSize {
        videoNaturalSize
    }

    var windowDuration: TimeInterval {
        min(effectiveDuration, Self.maxTimelineWindow)
    }

    var windowEnd: TimeInterval {
        min(effectiveDuration, windowStart + windowDuration)
    }

    var estimatedOutputSize: CGSize {
        let baseW = max(16, Int(round(videoNaturalSize.width)))
        let baseH = max(16, Int(round(videoNaturalSize.height)))
        return VideoGIFCreatorEngine.targetOutputSize(
            sourceWidth: baseW,
            sourceHeight: baseH,
            cropRect: cropRect,
            preset: qualityPreset
        )
    }

    // MARK: - Lifecycle

    func handleAppear() {
        PlayerViewModel.existingShared?.pause()
        if previewImage == nil {
            previewImage = PlayerViewModel.shared.backend.currentAmbientSampleImage(
                targetSize: CGSize(width: 640, height: 360)
            )
            if resolvedAsset == nil {
                videoNaturalSize = GIFStageLayoutMetrics.resolvedMediaSize(
                    resolvedNaturalSize: nil,
                    fallbackImageSize: previewImage?.size
                )
            }
        }
        livePreviewController.setEditingActive(generatedResult == nil && !isGenerating)
    }

    func handleDisappear() {
        previewTask?.cancel()
        filmstripTask?.cancel()
        generationID = nil
        generationTask?.cancel()
        toastTask?.cancel()
        livePreviewController.tearDown()
        VideoGIFCreatorEngine.cleanupTemporaryFile(at: generatedResult?.fileURL)
        generatedResult = nil
        isGenerating = false
        isSavingToPhotos = false
        toastMessage = nil
    }

    func loadVideoSource() async {
        livePreviewController.tearDown()
        isLoadingStream = true
        streamErrorMessage = nil

        do {
            let assetInfo = try await VideoGIFCreatorEngine.resolveAsset(for: source)
            guard !Task.isCancelled else { return }

            resolvedAsset = assetInfo
            if assetInfo.duration > 0 {
                effectiveDuration = assetInfo.duration
                timeRange = GIFTimeRange.initial(
                    around: initialTime,
                    totalDuration: assetInfo.duration
                )
                windowStart = Self.centeredWindowStart(
                    around: timeRange.start,
                    totalDuration: assetInfo.duration
                )
            }
            videoNaturalSize = GIFStageLayoutMetrics.resolvedMediaSize(
                resolvedNaturalSize: assetInfo.naturalSize,
                fallbackImageSize: previewImage?.size
            )

            isLoadingStream = false
            livePreviewController.setEditingActive(generatedResult == nil && !isGenerating)
            livePreviewController.bind(resolvedAsset: assetInfo, timeRange: timeRange)
            if previewImage == nil {
                schedulePreviewFrame(at: timeRange.start)
            }
            reloadFilmstrip()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            isLoadingStream = false
            streamErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Preview & Timeline Actions

    func beginTimelineScrub() {
        previewTask?.cancel()
        livePreviewController.beginRangeScrub()
    }

    func scrubTimeline(to time: TimeInterval) {
        activePreviewTime = time
        livePreviewController.scrub(to: time)
        if !livePreviewController.isReadyToPlay && previewImage == nil {
            schedulePreviewFrame(at: time)
        }
    }

    func endTimelineScrub(timeRange updatedRange: GIFTimeRange) {
        timeRange = updatedRange
        activePreviewTime = updatedRange.start
        livePreviewController.endRangeScrub(timeRange: updatedRange)
    }

    func schedulePreviewFrame(at time: TimeInterval) {
        activePreviewTime = time
        guard let asset = resolvedAsset?.asset else { return }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            if let frame = try? await VideoGIFCreatorEngine.extractPreviewFrame(
                from: asset,
                at: time
            ),
               !Task.isCancelled {
                self?.previewImage = frame
            }
        }
    }

    func reloadFilmstrip() {
        guard let asset = resolvedAsset?.asset else { return }
        let start = windowStart
        let end = windowEnd
        filmstripTask?.cancel()
        filmstripTask = Task { [weak self] in
            let thumbs = await VideoGIFCreatorEngine.extractFilmstrip(
                from: asset,
                windowStart: start,
                windowEnd: end,
                count: 10
            )
            guard !Task.isCancelled, !thumbs.isEmpty else { return }
            self?.filmstripImages = thumbs
        }
    }

    func shiftTimelineWindow(by delta: TimeInterval) {
        let maxStart = max(0, effectiveDuration - windowDuration)
        let nextWindowStart = min(max(windowStart + delta, 0), maxStart)
        guard abs(nextWindowStart - windowStart) > 0.01 else { return }
        windowStart = nextWindowStart

        let targetEnd = min(effectiveDuration, nextWindowStart + windowDuration)
        if timeRange.start < nextWindowStart || timeRange.end > targetEnd {
            let span = timeRange.duration
            let outside = timeRange.end <= nextWindowStart || timeRange.start >= targetEnd
            let clampedStart = outside
                ? nextWindowStart + (windowDuration - span) * 0.5
                : min(max(timeRange.start, nextWindowStart), targetEnd - span)
            timeRange = GIFTimeRange(start: clampedStart, end: clampedStart + span)
                .clamped(totalDuration: effectiveDuration)
            activePreviewTime = timeRange.start
            livePreviewController.updateTimeRange(timeRange, previewAt: timeRange.start)
            if !livePreviewController.isReadyToPlay {
                schedulePreviewFrame(at: timeRange.start)
            }
        }
        reloadFilmstrip()
    }

    func nudgeStart(by delta: TimeInterval) {
        let updated = timeRange.nudgingStart(by: delta, totalDuration: effectiveDuration)
        guard updated != timeRange else { return }
        timeRange = updated
        activePreviewTime = updated.start
        ensureTimeVisibleInWindow(updated.start)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        livePreviewController.updateTimeRange(updated, previewAt: updated.start)
        if !livePreviewController.isReadyToPlay {
            schedulePreviewFrame(at: updated.start)
        }
    }

    func nudgeEnd(by delta: TimeInterval) {
        let updated = timeRange.nudgingEnd(by: delta, totalDuration: effectiveDuration)
        guard updated != timeRange else { return }
        timeRange = updated
        activePreviewTime = updated.end
        ensureTimeVisibleInWindow(updated.end)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        livePreviewController.updateTimeRange(updated, previewAt: updated.end)
        if !livePreviewController.isReadyToPlay {
            schedulePreviewFrame(at: updated.end)
        }
    }

    private func ensureTimeVisibleInWindow(_ time: TimeInterval) {
        guard effectiveDuration > Self.maxTimelineWindow else { return }
        if time < windowStart || time > windowEnd {
            windowStart = Self.centeredWindowStart(
                around: time,
                totalDuration: effectiveDuration
            )
            reloadFilmstrip()
        }
    }

    // MARK: - GIF Generation

    func startGIFGeneration() {
        guard let asset = resolvedAsset?.asset, !isLoadingStream, generatedResult == nil, !isGenerating else { return }
        generationErrorMessage = nil
        isGenerating = true
        generationProgress = 0.02
        livePreviewController.setEditingActive(false)

        let currentRange = timeRange.clamped(totalDuration: effectiveDuration)
        let currentCrop = cropRect.clamped()
        let currentPreset = qualityPreset

        generationTask?.cancel()
        let id = UUID()
        generationID = id
        generationTask = Task { [weak self] in
            do {
                let result = try await VideoGIFCreatorEngine.generateGIF(
                    asset: asset,
                    timeRange: currentRange,
                    cropRect: currentCrop,
                    preset: currentPreset
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard self?.generationID == id else { return }
                        self?.generationProgress = progress
                    }
                }
                guard let self, self.generationID == id, !Task.isCancelled else {
                    VideoGIFCreatorEngine.cleanupTemporaryFile(at: result.fileURL)
                    return
                }
                self.generationID = nil
                self.isGenerating = false
                self.generatedResult = result
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                guard let self, self.generationID == id else { return }
                self.generationID = nil
                self.isGenerating = false
                if !(error is CancellationError) { self.generationErrorMessage = error.localizedDescription }
                self.livePreviewController.setEditingActive(true)
            }
        }
    }

    func cancelGIFGeneration() {
        generationID = nil
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        generationProgress = 0
        livePreviewController.setEditingActive(true)
    }

    func returnToEditor() {
        VideoGIFCreatorEngine.cleanupTemporaryFile(at: generatedResult?.fileURL)
        generatedResult = nil
        toastTask?.cancel()
        toastMessage = nil
        isSavingToPhotos = false
        livePreviewController.setEditingActive(true)
        if !livePreviewController.isReadyToPlay {
            schedulePreviewFrame(at: activePreviewTime)
        }
    }

    // MARK: - Export Actions

    func saveGIFToPhotos(_ result: GeneratedGIFResult) {
        guard !isSavingToPhotos, generatedResult?.fileURL == result.fileURL else { return }
        isSavingToPhotos = true
        let fileURL = result.fileURL

        Task { [weak self] in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard let self, self.generatedResult?.fileURL == fileURL else { return }
            guard status == .authorized || status == .limited else {
                self.isSavingToPhotos = false
                self.showToast(
                    String(localized: "Photo Library permission required"),
                    isError: true
                )
                return
            }

            do {
                try await Self.writeGIFToPhotoLibrary(data: result.data, filename: fileURL.lastPathComponent)
                guard self.generatedResult?.fileURL == fileURL else { return }
                self.isSavingToPhotos = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.showToast(String(localized: "Saved to Photos"), isError: false)
            } catch {
                guard self.generatedResult?.fileURL == fileURL else { return }
                self.isSavingToPhotos = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                self.showToast(String(localized: "Failed to save GIF"), isError: true)
            }
        }
    }

    private nonisolated static func writeGIFToPhotoLibrary(data: Data, filename: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = UTType.gif.identifier
            options.originalFilename = filename
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: options)
        }
    }

    func copyGIFToPasteboard(_ result: GeneratedGIFResult) {
        UIPasteboard.general.setData(result.data, forPasteboardType: UTType.gif.identifier)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(String(localized: "GIF Copied"), isError: false)
    }

    private func showToast(_ text: String, isError: Bool) {
        toastTask?.cancel()
        toastMessage = text
        toastIsError = isError
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Formatting & Window Helpers

    static func centeredWindowStart(
        around time: TimeInterval,
        totalDuration: TimeInterval
    ) -> TimeInterval {
        guard totalDuration > maxTimelineWindow else { return 0 }
        let centered = time - maxTimelineWindow * 0.35
        return min(max(centered, 0), totalDuration - maxTimelineWindow)
    }

    static func formatTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalTenths = Int(round(clamped * 10))
        let tenths = totalTenths % 10
        let totalSeconds = totalTenths / 10
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    static func formatByteCount(_ bytes: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
