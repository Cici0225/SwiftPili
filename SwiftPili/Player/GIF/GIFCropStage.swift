import AVFoundation
import UIKit

struct GIFCropGeometry {
    enum Target: Equatable { case move, resize(CropHandle) }
    let crop: NormalizedCropRect
    let size: CGSize

    var rect: CGRect {
        CGRect(x: crop.x * size.width, y: crop.y * size.height,
               width: crop.width * size.width, height: crop.height * size.height)
    }

    func point(_ handle: CropHandle) -> CGPoint {
        let left = max(3.5, rect.minX), right = min(size.width - 3.5, rect.maxX)
        let top = max(3.5, rect.minY), bottom = min(size.height - 3.5, rect.maxY)
        switch handle {
        case .topLeft: return CGPoint(x: left, y: top)
        case .topRight: return CGPoint(x: right, y: top)
        case .bottomLeft: return CGPoint(x: left, y: bottom)
        case .bottomRight: return CGPoint(x: right, y: bottom)
        case .top: return CGPoint(x: rect.midX, y: top)
        case .bottom: return CGPoint(x: rect.midX, y: bottom)
        case .left: return CGPoint(x: left, y: rect.midY)
        case .right: return CGPoint(x: right, y: rect.midY)
        }
    }

    func target(at location: CGPoint) -> Target? {
        guard size.width > 1, size.height > 1 else { return nil }
        if !crop.isFullFrame, rect.insetBy(dx: rect.width / 3, dy: rect.height / 3).contains(location) { return .move }
        var nearest: CropHandle?
        var distance = CGFloat.infinity
        for handle in CropHandle.allCases {
            let center = point(handle)
            let dx = abs(location.x - center.x), dy = abs(location.y - center.y)
            let d = dx * dx + dy * dy
            if dx <= 21, dy <= 21, d < distance {
                nearest = handle
                distance = d
            }
        }
        if let nearest { return .resize(nearest) }
        return !crop.isFullFrame && rect.contains(location) ? .move : nil
    }

    func update(_ target: Target, translation: CGPoint) -> NormalizedCropRect {
        guard size.width > 1, size.height > 1 else { return crop }
        let dx = translation.x / size.width, dy = translation.y / size.height
        switch target {
        case .move: return crop.translating(dx: dx, dy: dy)
        case .resize(let handle): return crop.resizing(handle: handle, dx: dx, dy: dy)
        }
    }
}

private final class GIFCropOverlay: UIView {
    var crop = NormalizedCropRect.full { didSet { if oldValue != crop { setNeedsDisplay() } } }
    var dragging = false { didSet { setNeedsDisplay() } }

    override func draw(_ rect: CGRect) {
        let geometry = GIFCropGeometry(crop: crop, size: bounds.size)
        let box = geometry.rect
        let frame = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 14)
        if !crop.isFullFrame {
            let mask = UIBezierPath(roundedRect: bounds, cornerRadius: 14)
            mask.addClip()
            mask.append(UIBezierPath(rect: box))
            mask.usesEvenOddFillRule = true
            UIColor.black.withAlphaComponent(0.55).setFill()
            mask.fill()
            UIColor.label.withAlphaComponent(0.16).setStroke()
            frame.stroke()
        }
        let outline = crop.isFullFrame ? frame : UIBezierPath(rect: box)
        UIColor.white.withAlphaComponent(crop.isFullFrame ? 0.85 : 1).setStroke()
        outline.lineWidth = 1.5
        outline.stroke()
        if dragging {
            let grid = UIBezierPath()
            for index in 1...2 {
                let x = box.minX + box.width * CGFloat(index) / 3
                let y = box.minY + box.height * CGFloat(index) / 3
                grid.move(to: CGPoint(x: x, y: box.minY))
                grid.addLine(to: CGPoint(x: x, y: box.maxY))
                grid.move(to: CGPoint(x: box.minX, y: y))
                grid.addLine(to: CGPoint(x: box.maxX, y: y))
            }
            grid.lineWidth = 0.7
            UIColor.white.withAlphaComponent(0.45).setStroke()
            grid.stroke()
        }
        UIColor.white.setStroke()
        for handle in CropHandle.allCases {
            let point = geometry.point(handle)
            let path = UIBezierPath()
            path.lineWidth = 4
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            switch handle {
            case .left, .right:
                path.move(to: CGPoint(x: point.x, y: point.y - 10))
                path.addLine(to: CGPoint(x: point.x, y: point.y + 10))
            case .top, .bottom:
                path.move(to: CGPoint(x: point.x - 10, y: point.y))
                path.addLine(to: CGPoint(x: point.x + 10, y: point.y))
            default:
                path.lineWidth = 3.5
                path.move(to: CGPoint(x: point.x + (point.x < box.midX ? 16 : -16), y: point.y))
                path.addLine(to: point)
                path.addLine(to: CGPoint(x: point.x, y: point.y + (point.y < box.midY ? 16 : -16)))
            }
            path.stroke()
        }
    }
}

final class GIFCropStage: UIView, UIGestureRecognizerDelegate {
    private let still = UIImageView()
    private let video = GIFLiveVideoContainerView()
    private let overlay = GIFCropOverlay()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let dimensions = UIButton(type: .system)
    private let loading = UIButton(type: .system)
    let reset = UIButton(type: .system)
    let playback = UIButton(type: .system)
    private weak var session: VideoGIFCreatorSession?
    private var drag: (geometry: GIFCropGeometry, target: GIFCropGeometry.Target)?
    private(set) lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(resize(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        still.contentMode = .scaleAspectFill
        still.backgroundColor = .black.withAlphaComponent(0.2)
        for media in [still, video] {
            media.layer.cornerRadius = 14
            media.layer.cornerCurve = .continuous
            media.clipsToBounds = true
            addSubview(media)
        }
        video.alpha = 0
        spinner.color = .white
        addSubview(spinner)
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.contentMode = .redraw
        overlay.isUserInteractionEnabled = false
        addSubview(overlay)
        for button in [dimensions, loading, reset, playback] {
            var config = UIButton.Configuration.filled()
            config.baseBackgroundColor = .black.withAlphaComponent(0.65)
            config.baseForegroundColor = .white
            config.cornerStyle = .capsule
            config.imagePadding = 5
            config.preferredSymbolConfigurationForImage = .init(pointSize: 11, weight: .semibold)
            config.contentInsets = .init(top: 5, leading: 9, bottom: 5, trailing: 9)
            config.titleTextAttributesTransformer = .init { incoming in
                var attributes = incoming
                attributes.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                return attributes
            }
            button.configuration = config
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            addSubview(button)
        }
        dimensions.isUserInteractionEnabled = false
        loading.isUserInteractionEnabled = false
        loading.configuration?.title = String(localized: "Loading video…")
        loading.configuration?.showsActivityIndicator = true
        reset.configuration?.title = String(localized: "Reset Crop")
        reset.configuration?.image = UIImage(systemName: "arrow.counterclockwise")
        reset.addAction(UIAction { [weak self] _ in
            guard let self, let session else { return }
            drag = nil
            overlay.dragging = false
            session.cropRect = .full
            UIView.transition(with: overlay, duration: 0.18, options: .transitionCrossDissolve) {
                self.overlay.crop = .full
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }, for: .primaryActionTriggered)
        playback.addAction(UIAction { [weak self] _ in self?.session?.livePreviewController.togglePlayPause() },
                           for: .primaryActionTriggered)
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ session: VideoGIFCreatorSession) {
        self.session = session
        let live = session.livePreviewController
        let player = live.hasBoundAsset ? live.player : nil
        if video.playerLayer.player !== player { video.playerLayer.player = player }
        let alpha: CGFloat = live.isReadyToPlay ? 1 : 0
        if video.alpha != alpha { UIView.animate(withDuration: 0.18) { self.video.alpha = alpha } }
        still.image = session.previewImage
        if session.isLoadingStream && still.image == nil && !live.isReadyToPlay { spinner.startAnimating() }
        else { spinner.stopAnimating() }
        overlay.crop = session.cropRect
        reset.isHidden = session.cropRect.isFullFrame
        loading.isHidden = !session.isLoadingStream
        playback.isHidden = !live.hasBoundAsset
        playback.configuration?.image = UIImage(systemName: live.isPlaying ? "pause.fill" : "play.fill")
        playback.accessibilityLabel = live.isPlaying ? String(localized: "Pause live preview") : String(localized: "Play live preview")
        let size = session.estimatedOutputSize
        dimensions.configuration?.title = "\(Int(size.width)) x \(Int(size.height))"
        setNeedsLayout()
    }

    func updatePlayback(_ time: TimeInterval) {
        guard let session, !playback.isHidden else { return }
        let timestamp = VideoGIFCreatorSession.formatTimestamp(time)
        let title = timestamp + String(format: " / %.1fs", session.timeRange.duration)
        guard playback.configuration?.title != title else { return }
        playback.configuration?.title = title
        playback.accessibilityValue = title
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for child in [still, video, overlay] { child.frame = bounds }
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
        for (start, end, top) in [(dimensions, reset, true), (playback, loading, false)] {
            let available = max(0, bounds.width - 24)
            let first = start.isHidden ? 0 : start.sizeThatFits(bounds.size).width
            let last = end.isHidden ? 0 : end.sizeThatFits(bounds.size).width
            let stacked = first > 0 && last > 0 && first + last + 4 > available
            let y = top ? 10 : max(0, bounds.height - 34)
            start.frame = CGRect(x: 12, y: y, width: min(first, available), height: 24)
            end.frame = CGRect(x: bounds.width - 12 - min(last, available), y: stacked ? y + (top ? 28 : -28) : y,
                               width: min(last, available), height: 24)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view = touch.view else { return false }
        return !view.isDescendant(of: reset) && !view.isDescendant(of: playback)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, let session else { return false }
        let translation = pan.translation(in: self), location = pan.location(in: self)
        let point = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        let geometry = GIFCropGeometry(crop: session.cropRect, size: bounds.size)
        guard let target = geometry.target(at: point) else { return false }
        drag = (geometry, target)
        return true
    }

    @objc private func resize(_ gesture: UIPanGestureRecognizer) {
        if let drag, gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
            let crop = drag.geometry.update(drag.target, translation: gesture.translation(in: self))
            session?.cropRect = crop
            overlay.crop = crop
        }
        overlay.dragging = gesture.state == .began || gesture.state == .changed
        if !overlay.dragging { drag = nil }
    }

    func detach() {
        session = nil
        drag = nil
        overlay.dragging = false
        video.playerLayer.player = nil
        still.image = nil
        spinner.stopAnimating()
    }
}
