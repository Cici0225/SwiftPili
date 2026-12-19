import Kingfisher
import ImageIO
import UIKit
import CoreImage

private struct PlayerAmbientAtlasProcessor: ImageProcessor {
    let tile: PlayerAmbientAtlasTile
    var identifier: String { tile.processorIdentifier }

    func process(item: ImageProcessItem, options: KingfisherParsedOptionsInfo) -> UIImage? {
        guard options.scaleFactor == 1, hasBoundedSource(item),
              let image = resolvedAtlasImage(from: item, options: options),
              let pixels = image.cgImage,
              pixels.width <= PlayerAmbientAtlasTile.maximumPixelEdge,
              pixels.height <= PlayerAmbientAtlasTile.maximumPixelEdge else { return nil }
        let expectedWidth = Double(pixels.height) * tile.aspect
        guard abs(Double(pixels.width) - expectedWidth) <= max(4, tile.aspect * 2),
              pixels.width >= tile.columns, pixels.height >= tile.rows else { return nil }
        let left = pixels.width * tile.column / tile.columns
        let top = pixels.height * tile.row / tile.rows
        let right = pixels.width * (tile.column + 1) / tile.columns
        let bottom = pixels.height * (tile.row + 1) / tile.rows
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        guard let cropped = pixels.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped, scale: 1, orientation: .up)
    }

    private func resolvedAtlasImage(
        from item: ImageProcessItem,
        options: KingfisherParsedOptionsInfo
    ) -> UIImage? {
        switch item {
        case .image(let image):
            return image
        case .data:
            return DownsamplingImageProcessor(size: tile.requestSize).process(item: item, options: options)
        }
    }

    private func hasBoundedSource(_ item: ImageProcessItem) -> Bool {
        let limit = PlayerAmbientAtlasTile.maximumPixelEdge
        switch item {
        case .image(let image):
            guard let pixels = image.cgImage else { return false }
            return pixels.width <= limit && pixels.height <= limit
        case .data(let data):
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
            return width > 0 && height > 0 && width <= limit && height <= limit
        }
    }
}

@MainActor
final class AmbientLiveLayerHostView: UIView {
    var reduceMotion = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        layer.contentsGravity = .resizeAspectFill
        layer.opacity = 0
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            AmbientLiveFrameBroadcaster.shared.register(self)
        } else {
            AmbientLiveFrameBroadcaster.shared.unregister(self)
            apply(frame: nil, animated: false)
        }
    }

    func apply(frame: CGImage?, animated: Bool) {
        if let frame {
            if animated, !reduceMotion, !UIAccessibility.isReduceMotionEnabled {
                let transition = CATransition()
                transition.type = .fade
                transition.duration = 0.45
                transition.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
                layer.add(transition, forKey: "ambientFade")
            } else {
                layer.removeAnimation(forKey: "ambientFade")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = frame
            layer.opacity = 1
            CATransaction.commit()
        } else {
            layer.removeAnimation(forKey: "ambientFade")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = nil
            layer.opacity = 0
            CATransaction.commit()
        }
    }
}

struct AmbientImageProcessor: ImageProcessor {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    let tile: PlayerAmbientAtlasTile?
    let radius: CGFloat
    var box = PlayerAmbientPolicy.analysisBox
    var saturation = PlayerAmbientPolicy.saturation
    var identifier: String {
        "com.swiftpili.ambient.blur.v1.\(box.width)x\(box.height).\(radius).\(saturation).\(tile?.processorIdentifier ?? "cover")"
    }

    func process(item: ImageProcessItem, options: KingfisherParsedOptionsInfo) -> UIImage? {
        let image: UIImage?
        if let tile {
            image = PlayerAmbientAtlasProcessor(tile: tile).process(item: item, options: options)
        } else {
            image = DownsamplingImageProcessor(size: box).process(item: item, options: options)
        }
        guard let pixels = image?.cgImage, let rendered = render(pixels) else { return nil }
        return UIImage(cgImage: rendered)
    }

    func render(_ pixels: CGImage) -> CGImage? {
        let rect = CGRect(origin: .zero, size: box)
        let input = CIImage(cgImage: pixels)
        let scale = PlayerAmbientPolicy.scale(from: input.extent.size, toCover: rect.size)
        let fill = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = fill.transformed(by: CGAffineTransform(translationX: rect.midX - fill.extent.midX,
                                                              y: rect.midY - fill.extent.midY))
        let output = centered.cropped(to: rect).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
        return Self.context.createCGImage(output, from: rect)
    }
}

final class PlayerAmbientArtworkView: UIView {
    enum Style: Equatable {
        case fullscreen(portrait: Bool)
        case cinematic(safeTop: CGFloat, playerHeight: CGFloat?)
    }

    private let content = UIView()
    private let fallback = UIImageView()
    private let preview = UIImageView()
    private let live = AmbientLiveLayerHostView()
    private let radial = CAGradientLayer()
    private let vertical = CAGradientLayer()
    private var style = Style.fullscreen(portrait: false)
    private var source: PlayerAmbientSource?
    private var loadedCover: String?
    private var loadedPreview: PlayerAmbientArtwork?
    private var blurRadius: CGFloat = 0
    private var increasedContrast = false
    private var foreground = UIApplication.shared.applicationState != .background
    private var retired = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.035, alpha: 1)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        content.clipsToBounds = true
        radial.type = .radial
        content.layer.mask = radial
        addSubview(content)
        content.addSubview(fallback)
        content.addSubview(preview)
        let center = NotificationCenter.default
        for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification,
                     UIApplication.didEnterBackgroundNotification] {
            center.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func activityChanged(_ notice: Notification) {
        foreground = notice.name != UIApplication.didEnterBackgroundNotification
        syncVisibility()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncVisibility()
        setNeedsLayout()
    }

    func configure(source: PlayerAmbientSource?, style: Style, increasedContrast: Bool, reduceMotion: Bool) {
        guard !retired else { return }
        self.style = style
        self.source = source
        self.increasedContrast = increasedContrast
        live.reduceMotion = reduceMotion
        if reduceMotion {
            live.layer.removeAnimation(forKey: "ambientFade")
            preview.layer.removeAllAnimations()
            fallback.layer.removeAllAnimations()
        }
        syncVisibility()
        setNeedsLayout()
    }

    func detach() {
        retired = true
        NotificationCenter.default.removeObserver(self)
        source = nil
        syncVisibility()
    }

    private var previewArtwork: PlayerAmbientArtwork? {
        guard let source, source.artwork.tile != nil || source.artwork.url != source.fallbackCover else { return nil }
        return source.artwork
    }

    private func syncVisibility() {
        content.isHidden = window == nil || !foreground || source == nil || retired || bounds.isEmpty
        // Invalidate obsolete requests immediately, even if layout is deferred.
        if loadedCover != nil, content.isHidden || loadedCover != source?.fallbackCover {
            clear(fallback)
            loadedCover = nil
        }
        if loadedPreview != nil, content.isHidden || loadedPreview != previewArtwork {
            clear(preview)
            loadedPreview = nil
        }
        if content.isHidden {
            live.removeFromSuperview()
        } else if live.superview == nil {
            content.addSubview(live)
        }
    }

    private func clear(_ image: UIImageView) {
        image.kf.cancelDownloadTask()
        image.kf.setImage(with: nil as URL?)
        image.layer.removeAllAnimations()
        image.image = nil
    }

    private func load(_ artwork: PlayerAmbientArtwork?, into image: UIImageView, duration: Double) {
        clear(image)
        guard let artwork, !artwork.url.hasPrefix("ambient://") else { return }
        let url: URL?
        if let tile = artwork.tile { url = tile.resizedURL(artwork.url) }
        else {
            url = UIKitCoverPipeline.request(urlString: artwork.url, drawnBox: PlayerAmbientPolicy.analysisBox, scale: 1).url
        }
        guard let url else { return }
        var options: KingfisherOptionsInfo = [
            .processor(AmbientImageProcessor(tile: artwork.tile, radius: blurRadius)), .scaleFactor(1),
            .onlyLoadFirstFrame, .backgroundDecode
        ]
        if artwork.tile != nil { options.append(.cacheOriginalImage) }
        if !live.reduceMotion { options.append(contentsOf: [.transition(.fade(duration)), .forceTransition]) }
        image.kf.setImage(with: url, options: options)
    }

    private func updateArtwork(_ next: PlayerAmbientSource, radius: CGFloat, duration: Double) {
        let resized = blurRadius != radius
        blurRadius = radius
        if resized || loadedCover != next.fallbackCover {
            loadedCover = next.fallbackCover
            load(next.fallbackCover.map { PlayerAmbientArtwork(url: $0) }, into: fallback, duration: duration)
        }
        if resized || loadedPreview != previewArtwork {
            loadedPreview = previewArtwork
            load(loadedPreview, into: preview, duration: duration)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncVisibility()
        guard !content.isHidden, let source else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let imageRect: CGRect
        let radius: CGFloat
        let duration: Double
        switch style {
        case .fullscreen(let portrait):
            content.frame = bounds
            content.alpha = portrait ? PlayerAmbientPolicy.storyImmersiveOpacity(isIncreasedContrast: increasedContrast)
                : PlayerAmbientPolicy.unifiedOpacity(isIncreasedContrast: increasedContrast)
            radial.mask = nil
            radial.frame = content.bounds
            radial.startPoint = CGPoint(x: 0.5, y: 0.5)
            let edge = max(bounds.width, bounds.height) * 0.66
            radial.endPoint = CGPoint(x: 0.5 + edge / bounds.width, y: 0.5 + edge / bounds.height)
            let stops: [CGFloat] = portrait ? [0, 0.75, 1] : [0, 0.68, 0.92, 1]
            let alpha: [CGFloat] = portrait ? [1, 0.96, 0.86] : [1, 0.92, 0.58, 0.32]
            let start = min(1, 16 / edge)
            radial.locations = stops.map { NSNumber(value: start + (1 - start) * $0) }
            radial.colors = alpha.map { UIColor.white.withAlphaComponent($0).cgColor }
            let box = PlayerAmbientPolicy.analysisBox
            let scale = PlayerAmbientPolicy.scale(from: box, toCover: bounds.size)
            imageRect = CGRect(x: content.bounds.midX - box.width * scale / 2, y: content.bounds.midY - box.height * scale / 2,
                               width: box.width * scale, height: box.height * scale)
            live.frame = content.bounds
            radius = PlayerAmbientPolicy.blurRadius
            duration = PlayerAmbientPolicy.crossFadeDuration
        case let .cinematic(safeTop, playerHeight):
            let envelope = CinematicBackdropEnvelope.make(for: bounds.size, safeTop: safeTop, inlinePlayerHeight: playerHeight)
            content.frame = CGRect(x: 0, y: 0, width: bounds.width, height: envelope.height)
            content.alpha = PlayerAmbientPolicy.unifiedOpacity(isIncreasedContrast: increasedContrast)
            radial.frame = content.bounds
            radial.startPoint = CGPoint(x: 0.5, y: envelope.playerCenterFraction)
            radial.endPoint = CGPoint(x: 0.5 + envelope.radialRadiusX / bounds.width,
                                      y: envelope.playerCenterFraction + envelope.radialRadiusY / envelope.height)
            radial.locations = envelope.radialStops.map { NSNumber(value: $0.location) }
            radial.colors = envelope.radialStops.map { UIColor.white.withAlphaComponent($0.opacity).cgColor }
            vertical.frame = radial.bounds
            vertical.locations = envelope.verticalStops.map { NSNumber(value: $0.location) }
            vertical.colors = envelope.verticalStops.map { UIColor.white.withAlphaComponent($0.opacity).cgColor }
            radial.mask = vertical
            imageRect = content.bounds.insetBy(dx: -(bounds.width * 0.19 + 48), dy: -48)
            live.frame = imageRect
            // Quantize the blur at analysis resolution so resizing a split view cannot flood the image cache.
            let ratio = PlayerAmbientPolicy.analysisBox.width / imageRect.width
            radius = max(1, (CinematicBackdropEnvelope.unifiedBlurRadius * ratio).rounded())
            duration = 1.05
        }
        fallback.frame = imageRect
        preview.frame = imageRect
        updateArtwork(source, radius: radius, duration: duration)
    }
}
