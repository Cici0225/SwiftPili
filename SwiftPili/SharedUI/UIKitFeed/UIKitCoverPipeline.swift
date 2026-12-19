import Kingfisher
import UIKit

enum UIKitCoverPipeline {
    enum LoadState: Equatable {
        case empty
        case loading
        case loaded(fromMemory: Bool)
        case failed
    }

    struct CoverRequest: Equatable, Sendable {
        let url: URL?
        let requestBox: CGSize
        let scale: CGFloat
        let displayMode: CoverDisplayMode
        let sourceURL: String
        let bypassesDownsampling: Bool
        let onlyLoadFirstFrame: Bool

        init(
            url: URL?,
            requestBox: CGSize,
            scale: CGFloat,
            displayMode: CoverDisplayMode,
            sourceURL: String,
            bypassesDownsampling: Bool = false,
            onlyLoadFirstFrame: Bool = true
        ) {
            let validBox = requestBox.width > 0 && requestBox.height > 0
                && Int(exactly: requestBox.width.rounded()) != nil
                && Int(exactly: requestBox.height.rounded()) != nil
            self.url = validBox || bypassesDownsampling ? url : nil
            self.requestBox = validBox ? requestBox : .zero
            self.scale = UIKitCoverPipeline.validScale(scale)
            self.displayMode = displayMode
            self.sourceURL = sourceURL
            self.bypassesDownsampling = bypassesDownsampling
            self.onlyLoadFirstFrame = onlyLoadFirstFrame
        }

        var contentMode: UIView.ContentMode {
            displayMode == .fill ? .scaleAspectFill : .scaleAspectFit
        }
    }

    static func validScale(_ scale: CGFloat) -> CGFloat {
        scale > 0 && Int(exactly: (scale * 10).rounded()) != nil ? scale : 1
    }

    @MainActor
    static func resolvedDisplayScale(for view: UIView? = nil, explicit: CGFloat? = nil) -> CGFloat {
        if let explicit, explicit.isFinite, explicit > 0 {
            return explicit
        }
        if let view {
            let traitScale = view.traitCollection.displayScale
            if traitScale.isFinite, traitScale > 0 {
                return traitScale
            }
            if let screenScale = view.window?.windowScene?.screen.scale, screenScale.isFinite, screenScale > 0 {
                return screenScale
            }
        }
        let currentScale = UITraitCollection.current.displayScale
        if currentScale.isFinite, currentScale > 0 {
            return currentScale
        }
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene {
                let scale = windowScene.screen.scale
                if scale.isFinite, scale > 0 {
                    return scale
                }
            }
        }
        return 3
    }

    private struct RequestSpec {
        let sourceURL: String
        let drawnBox: CGSize
        let displayMode: CoverDisplayMode
        let requestsServerCrop: Bool
        let headroom: CoverRequestHeadroom
        let scale: CGFloat
        let onlyLoadFirstFrame: Bool
    }

    static func request(
        sources: VideoCoverSources,
        drawnBox: CGSize,
        presentation: CoverPresentation,
        scale: CGFloat,
        headroom: CoverRequestHeadroom = .officialCoverAspects
    ) -> CoverRequest {
        makeRequest(RequestSpec(
            sourceURL: presentation.url(for: sources),
            drawnBox: drawnBox,
            displayMode: presentation.display,
            requestsServerCrop: false,
            headroom: headroom,
            scale: scale,
            onlyLoadFirstFrame: true
        ))
    }

    static func request(
        urlString: String,
        drawnBox: CGSize,
        displayMode: CoverDisplayMode = .fill,
        requestsServerCrop: Bool = false,
        scale: CGFloat,
        onlyLoadFirstFrame: Bool = true
    ) -> CoverRequest {
        makeRequest(RequestSpec(
            sourceURL: urlString.trimmingCharacters(in: .whitespacesAndNewlines),
            drawnBox: drawnBox,
            displayMode: displayMode,
            requestsServerCrop: requestsServerCrop,
            headroom: .none,
            scale: scale,
            onlyLoadFirstFrame: onlyLoadFirstFrame
        ))
    }

    static func avatarRequest(
        urlString: String?,
        pointSize: CGFloat,
        scale: CGFloat
    ) -> CoverRequest {
        let safeScale = validScale(scale)
        let trimmed = urlString?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let box = CGSize(width: pointSize, height: pointSize)
        guard !trimmed.isEmpty, pointSize > 1 else {
            return CoverRequest(
                url: nil,
                requestBox: box,
                scale: safeScale,
                displayMode: .fill,
                sourceURL: trimmed
            )
        }
        let pixelSize = CGSize(width: pointSize * safeScale, height: pointSize * safeScale)
        let resized = trimmed.biliResized(toPixel: pixelSize, crop: true)
        return CoverRequest(
            url: URL(string: resized),
            requestBox: box,
            scale: safeScale,
            displayMode: .fill,
            sourceURL: trimmed,
            onlyLoadFirstFrame: true
        )
    }

    private struct OptionsCacheKey: Hashable, Sendable {
        let widthPoints: Int
        let heightPoints: Int
        let scaleTenths: Int
        let bypassesDownsampling: Bool
        let onlyLoadFirstFrame: Bool
    }

    private struct CachedOptionsEntry {
        let options: KingfisherOptionsInfo
        let processorIdentifier: String
    }

    @MainActor private static var optionsCache: [OptionsCacheKey: CachedOptionsEntry] = [:]

    @MainActor
    static func invalidateOptionsCache() {
        optionsCache.removeAll(keepingCapacity: true)
    }

    @MainActor
    private static func cachedOptionsEntry(for request: CoverRequest) -> CachedOptionsEntry {
        let key = OptionsCacheKey(
            widthPoints: Int(request.requestBox.width.rounded()),
            heightPoints: Int(request.requestBox.height.rounded()),
            scaleTenths: Int((request.scale * 10).rounded()),
            bypassesDownsampling: request.bypassesDownsampling,
            onlyLoadFirstFrame: request.onlyLoadFirstFrame
        )
        if let cached = optionsCache[key] {
            return cached
        }
        // Strip .backgroundDecode when DownsamplingImageProcessor is active because
        // CGImageSourceCreateThumbnailAtIndex already produces a fully decoded CGImage;
        // keeping .backgroundDecode forces a second full-bitmap redraw on every image.
        var items = KingfisherManager.shared.defaultOptions.filter { option in
            if !request.bypassesDownsampling, case .backgroundDecode = option {
                return false
            }
            return true
        }
        let processorID: String
        if !request.bypassesDownsampling {
            let processor = DownsamplingImageProcessor(size: request.requestBox)
            processorID = processor.identifier
            items.append(.processor(processor))
            items.append(.cacheOriginalImage)
        } else {
            processorID = ""
            items.append(.backgroundDecode)
        }
        if request.onlyLoadFirstFrame {
            items.append(.onlyLoadFirstFrame)
        }
        items.append(contentsOf: [
            .scaleFactor(request.scale),
            .transition(.none),
        ])
        let entry = CachedOptionsEntry(options: items, processorIdentifier: processorID)
        if optionsCache.count >= 512 {
            optionsCache.removeAll(keepingCapacity: true)
        }
        optionsCache[key] = entry
        return entry
    }

    @MainActor
    static func options(for request: CoverRequest) -> KingfisherOptionsInfo {
        cachedOptionsEntry(for: request).options
    }

    @MainActor
    static func memoryCacheKey(for url: URL, request: CoverRequest) -> String {
        let processorID = cachedOptionsEntry(for: request).processorIdentifier
        let base = url.cacheKey
        return processorID.isEmpty ? base : "\(base)@\(processorID)"
    }

    @MainActor
    static func apply(
        to imageView: UIImageView,
        request: CoverRequest,
        activeRequest: inout CoverRequest?,
        placeholderImage: UIImage? = nil,
        setsDefaultBackground: Bool = true,
        onStateChange: ((LoadState) -> Void)? = nil
    ) {
        if imageView.contentMode != request.contentMode {
            imageView.contentMode = request.contentMode
        }
        if !imageView.clipsToBounds {
            imageView.clipsToBounds = true
        }
        if setsDefaultBackground, imageView.backgroundColor == nil {
            imageView.backgroundColor = .secondarySystemBackground
        }

        guard activeRequest != request else { return }
        activeRequest = request

        guard let url = request.url else {
            replaceImage(on: imageView, with: placeholderImage)
            onStateChange?(.empty)
            return
        }

        let entry = cachedOptionsEntry(for: request)
        let cacheKey = entry.processorIdentifier.isEmpty
            ? url.cacheKey
            : "\(url.cacheKey)@\(entry.processorIdentifier)"

        // Fast synchronous RAM lookup: avoids .asyncCacheTypeCheck's 1-frame blank flicker
        // and skips Kingfisher task/options allocation on already-decoded images.
        if let cached = KingfisherManager.shared.cache.memoryStorage.value(forKey: cacheKey) {
            replaceImage(on: imageView, with: cached)
            onStateChange?(.loaded(fromMemory: true))
            return
        }

        if imageView.kf.taskIdentifier != nil { imageView.kf.cancelDownloadTask() }
        onStateChange?(.loading)
        if let onStateChange {
            imageView.kf.setImage(
                with: url,
                placeholder: placeholderImage,
                options: entry.options
            ) { result in
                switch result {
                case .success(let value):
                    onStateChange(.loaded(fromMemory: value.cacheType == .memory))
                case .failure(let error):
                    guard !error.isTaskCancelled, !error.isNotCurrentTask else { return }
                    onStateChange(.failed)
                }
            }
        } else {
            imageView.kf.setImage(
                with: url,
                placeholder: placeholderImage,
                options: entry.options
            )
        }
    }

    @MainActor
    static func cancel(
        on imageView: UIImageView,
        activeRequest: inout CoverRequest?,
        placeholderImage: UIImage? = nil
    ) {
        replaceImage(on: imageView, with: placeholderImage)
        activeRequest = nil
    }

    @MainActor
    private static func replaceImage(on imageView: UIImageView, with image: UIImage?) {
        if imageView.kf.taskIdentifier != nil {
            // A disk-cache hit can already have a main-thread completion queued. Retire its
            // identifier as well as the download so it cannot overwrite a reused cell.
            imageView.kf.cancelDownloadTask()
            imageView.kf.setImage(with: nil as URL?)
        }
        imageView.image = image
    }

    private static func makeRequest(_ spec: RequestSpec) -> CoverRequest {
        let safeScale = validScale(spec.scale)
        let whole = CGSize(
            width: spec.drawnBox.width.rounded(),
            height: spec.drawnBox.height.rounded()
        )
        let quantized = ImagePipelinePolicy.quantizedRequestBox(whole)
        let requestBox: CGSize = if spec.requestsServerCrop && whole.width > 1 && whole.height > 1 {
            serverCropBox(quantized, drawnBox: whole)
        } else if spec.displayMode == .fill {
            spec.headroom.box(quantized, drawnBox: whole)
        } else {
            quantized
        }

        guard !spec.sourceURL.isEmpty, requestBox.width > 1, requestBox.height > 1 else {
            return CoverRequest(
                url: nil,
                requestBox: requestBox,
                scale: safeScale,
                displayMode: spec.displayMode,
                sourceURL: spec.sourceURL,
                onlyLoadFirstFrame: spec.onlyLoadFirstFrame
            )
        }
        let pixelSize = CGSize(
            width: requestBox.width * safeScale,
            height: requestBox.height * safeScale
        )
        let resized = spec.sourceURL.biliResized(toPixel: pixelSize, crop: spec.requestsServerCrop)
        return CoverRequest(
            url: URL(string: resized),
            requestBox: requestBox,
            scale: safeScale,
            displayMode: spec.displayMode,
            sourceURL: spec.sourceURL,
            onlyLoadFirstFrame: spec.onlyLoadFirstFrame
        )
    }

    private static func serverCropBox(_ requested: CGSize, drawnBox drawn: CGSize) -> CGSize {
        guard drawn.width > 1, drawn.height > 1,
              requested.width > 1, requested.height > 1,
              drawn.width.isFinite, drawn.height.isFinite,
              requested.width.isFinite, requested.height.isFinite
        else { return requested }
        let factor = max(1, requested.width / drawn.width, requested.height / drawn.height)
        return CGSize(
            width: (drawn.width * factor).rounded(),
            height: (drawn.height * factor).rounded()
        )
    }
}

@MainActor
final class UIKitPrefetchCoordinator {
    private static let maxConcurrentPrefetches = 6
    var isActive = true {
        didSet {
            if oldValue && !isActive { cancelAll() }
        }
    }

    private struct QueuedJob {
        let token: UInt64
        let indexPath: IndexPath
        let url: URL
        let options: KingfisherOptionsInfo
    }

    private struct ActiveJob {
        let token: UInt64
        let indexPath: IndexPath
        let task: DownloadTask?
    }

    private var nextToken: UInt64 = 0
    private var trackedIndexPaths: Set<IndexPath> = []
    private var pendingQueue: [QueuedJob] = []
    private var activeJobs: [UInt64: ActiveJob] = [:]

    func prefetch(
        at indexPaths: [IndexPath],
        requestForIndexPath: (IndexPath) -> UIKitCoverPipeline.CoverRequest?
    ) {
        prefetch(at: indexPaths) { indexPath in
            requestForIndexPath(indexPath).map { [$0] } ?? []
        }
    }

    func prefetch(
        at indexPaths: [IndexPath],
        requestsForIndexPath: (IndexPath) -> [UIKitCoverPipeline.CoverRequest]
    ) {
        guard isActive else { return }
        let memoryCache = KingfisherManager.shared.cache.memoryStorage
        for indexPath in indexPaths where !trackedIndexPaths.contains(indexPath) {
            let valid = requestsForIndexPath(indexPath).filter { $0.url != nil }
            guard !valid.isEmpty else { continue }
            var addedAny = false
            for request in valid {
                guard let url = request.url else { continue }
                let computedKey = UIKitCoverPipeline.memoryCacheKey(for: url, request: request)
                if memoryCache.isCached(forKey: computedKey) {
                    continue
                }
                let options = UIKitCoverPipeline.options(for: request)
                nextToken &+= 1
                pendingQueue.append(QueuedJob(
                    token: nextToken,
                    indexPath: indexPath,
                    url: url,
                    options: options
                ))
                addedAny = true
            }
            if addedAny {
                trackedIndexPaths.insert(indexPath)
            }
        }
        drainQueue()
    }

    func cancelPrefetching(at indexPaths: [IndexPath]) {
        guard !indexPaths.isEmpty else { return }
        let cancelSet = Set(indexPaths)
        trackedIndexPaths.subtract(cancelSet)
        if !pendingQueue.isEmpty {
            pendingQueue.removeAll { cancelSet.contains($0.indexPath) }
        }
        let tokensToCancel = activeJobs.values
            .filter { cancelSet.contains($0.indexPath) }
            .map(\.token)
        for token in tokensToCancel {
            if let job = activeJobs.removeValue(forKey: token) {
                job.task?.cancel()
            }
        }
        drainQueue()
    }

    func cancelAll() {
        trackedIndexPaths.removeAll(keepingCapacity: true)
        pendingQueue.removeAll(keepingCapacity: true)
        for job in activeJobs.values {
            job.task?.cancel()
        }
        activeJobs.removeAll(keepingCapacity: true)
    }

    private func drainQueue() {
        while activeJobs.count < Self.maxConcurrentPrefetches, !pendingQueue.isEmpty {
            let job = pendingQueue.removeFirst()
            guard trackedIndexPaths.contains(job.indexPath) else { continue }
            let token = job.token
            let indexPath = job.indexPath
            let task = KingfisherManager.shared.retrieveImage(
                with: job.url,
                options: job.options
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.completeJob(token: token, indexPath: indexPath)
                }
            }
            activeJobs[token] = ActiveJob(token: token, indexPath: indexPath, task: task)
        }
    }

    private func completeJob(token: UInt64, indexPath: IndexPath) {
        guard activeJobs.removeValue(forKey: token) != nil else { return }
        let stillHasWork = pendingQueue.contains { $0.indexPath == indexPath }
            || activeJobs.values.contains { $0.indexPath == indexPath }
        if !stillHasWork {
            trackedIndexPaths.remove(indexPath)
        }
        drainQueue()
    }
}
