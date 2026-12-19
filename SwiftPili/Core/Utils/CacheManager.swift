import Foundation
import ImageIO
import Kingfisher
import UniformTypeIdentifiers

enum CacheManager {
    static let sizeLimitKey = "cache_size_limit_mb"
    static let sizeLimitChoices = [100, 250, 500, 1024, 0]

    static var sizeLimitMB: Int {
        normalizedSizeLimitMB(UserDefaults.standard.object(forKey: sizeLimitKey) as? Int)
    }

    static func normalizedSizeLimitMB(_ limit: Int?) -> Int {
        guard let limit, sizeLimitChoices.contains(limit) else { return 500 }
        return limit
    }

    static func apply() {
        let mb = sizeLimitMB
        ImageCache.default.diskStorage.config.sizeLimit = mb == 0 ? 0 : UInt(mb) * 1024 * 1024
        ImageCache.default.memoryStorage.config.totalCostLimit = 120 * 1024 * 1024

        let transition = ImagePipelinePolicy.fadeSeconds(reduceMotion: false)
            .map { ImageTransition.fade($0) } ?? ImageTransition.none
        KingfisherManager.shared.defaultOptions = [
            .transition(transition),
            .backgroundDecode,
            .cacheSerializer(FastCoverCacheSerializer.shared),
            .diskCacheAccessExtendingExpiration(.none),
            .retryStrategy(DelayRetryStrategy(maxRetryCount: 2, retryInterval: .seconds(1))),
        ]

        if ImagePipelinePolicy.usesAsyncCacheTypeCheck {
            KingfisherManager.shared.defaultOptions.append(.asyncCacheTypeCheck)
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                UIKitCoverPipeline.invalidateOptionsCache()
            }
        } else {
            Task { @MainActor in
                UIKitCoverPipeline.invalidateOptionsCache()
            }
        }

        ImageDownloader.default.downloadTimeout = 8
    }

    static func cleanExpiredDiskCache() {
        ImageCache.default.cleanExpiredDiskCache()
    }

    static func performLaunchCleanup() {
        apply()
        cleanExpiredDiskCache()
    }

    static func currentDiskUsage() async -> UInt {
        await withCheckedContinuation { continuation in
            ImageCache.default.calculateDiskStorageSize { result in
                continuation.resume(returning: (try? result.get()) ?? 0)
            }
        }
    }

    static func clearAll() async {
        ImageCache.default.clearMemoryCache()
        await withCheckedContinuation { continuation in
            ImageCache.default.clearDiskCache {
                continuation.resume()
            }
        }
        URLCache.shared.removeAllCachedResponses()
        HomeFeedSnapshotStore.shared.clear()
        await SmartCDNSelector.shared.invalidateCache(reason: "manual Clear Cache")
    }

    private nonisolated(unsafe) static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    static func format(_ bytes: UInt) -> String {
        byteFormatter.string(fromByteCount: Int64(clamping: bytes))
    }
}

struct FastCoverCacheSerializer: CacheSerializer {
    static let shared = FastCoverCacheSerializer()

    func data(with image: KFCrossPlatformImage, original: Data?) -> Data? {
        // Store the compact server-resized original CDN bytes directly (zero CPU JPEG/HEIC
        // re-encoding during rapid 120Hz scrolling). Processed bitmaps stay in RAM cache
        // and re-decode quickly from the cached original bytes on a cold launch.
        if let original, !original.isEmpty {
            return original
        }
        return nil
    }

    func image(with data: Data, options: KingfisherParsedOptionsInfo) -> KFCrossPlatformImage? {
        DefaultCacheSerializer.default.image(with: data, options: options)
    }

    private static func heicData(for cgImage: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest), data.length > 0 else { return nil }
        return data as Data
    }

    private static func hasAlpha(_ image: KFCrossPlatformImage) -> Bool {
        guard let alpha = image.cgImage?.alphaInfo else { return false }
        switch alpha {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return false
        }
    }
}
