import UIKit

struct GIFTrimTrack {
    enum Target: Equatable { case start, end, selection }

    let range: GIFTimeRange
    let windowStart: TimeInterval
    let windowEnd: TimeInterval
    let duration: TimeInterval
    let width: CGFloat

    private var span: TimeInterval { max(0.1, windowEnd - windowStart) }
    private var grip: CGFloat { min(14, width / 2) }

    private func x(_ time: TimeInterval) -> CGFloat {
        CGFloat(min(1, max(0, (time - windowStart) / span))) * width
    }

    var selection: CGRect {
        let length = max(2 * grip, x(range.end) - x(range.start))
        return CGRect(x: min(x(range.start), width - length), y: 0, width: length, height: 52)
    }

    func playhead(_ time: TimeInterval) -> CGFloat {
        min(max(x(time), selection.minX + grip), selection.maxX - grip)
    }

    func target(at x: CGFloat) -> Target? {
        let rect = selection
        guard x >= rect.minX - 11, x <= rect.maxX + 11 else { return nil }
        // Keep a movable center even when a short clip is narrower than both hit areas.
        let zone = min(25, rect.width / 3)
        if x < rect.minX + zone { return .start }
        if x > rect.maxX - zone { return .end }
        return .selection
    }

    func update(_ target: Target, translation: CGFloat) -> GIFTimeRange {
        let delta = Double(translation / max(1, width)) * span
        switch target {
        case .start: return range.updatingStart(range.start + delta, totalDuration: duration)
        case .end: return range.updatingEnd(range.end + delta, totalDuration: duration)
        case .selection: return range.shifting(by: delta, totalDuration: duration)
        }
    }
}

final class GIFTimelineTrimmer: UIView, UIGestureRecognizerDelegate {
    private let strip = UIStackView()
    private let shadeLeft = UIView(), shadeRight = UIView()
    private let upper = UIView(), lower = UIView()
    private let left = UIView(), right = UIView()
    private let playhead = UIView()
    private weak var session: VideoGIFCreatorSession?
    private var drag: (track: GIFTrimTrack, target: GIFTrimTrack.Target)?
    private var playbackTime: TimeInterval?
    private(set) lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(scrub(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        clipsToBounds = true
        backgroundColor = .tertiarySystemFill
        strip.distribution = .fillEqually
        strip.semanticContentAttribute = .forceLeftToRight
        for child in [strip, shadeLeft, shadeRight, upper, lower, playhead, left, right] {
            child.isUserInteractionEnabled = false
            addSubview(child)
        }
        for shade in [shadeLeft, shadeRight] { shade.backgroundColor = .black.withAlphaComponent(0.55) }
        for edge in [upper, lower, left, right] { edge.backgroundColor = .biliAccent }
        for handle in [left, right] {
            handle.layer.cornerRadius = 5
            let mark = UIView()
            mark.backgroundColor = .white
            mark.layer.cornerRadius = 1.25
            handle.addSubview(mark)
        }
        playhead.backgroundColor = .white
        playhead.layer.cornerRadius = 1.25
        playhead.layer.shadowOpacity = 0.45
        playhead.layer.shadowRadius = 1.5
        playhead.layer.shadowOffset = .zero
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ session: VideoGIFCreatorSession) {
        self.session = session
        let images = session.filmstripImages
        while strip.arrangedSubviews.count > images.count { strip.arrangedSubviews.last?.removeFromSuperview() }
        while strip.arrangedSubviews.count < images.count {
            let image = UIImageView()
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            strip.addArrangedSubview(image)
        }
        for (view, image) in zip(strip.arrangedSubviews, images) {
            if let thumb = view as? UIImageView, thumb.image !== image { thumb.image = image }
        }
        setNeedsLayout()
    }

    private var track: GIFTrimTrack? {
        guard let session, bounds.width > 0 else { return nil }
        return GIFTrimTrack(range: session.timeRange, windowStart: session.windowStart, windowEnd: session.windowEnd,
                            duration: session.effectiveDuration, width: bounds.width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let track else { return }
        strip.frame = bounds
        let rect = track.selection
        let h = bounds.height
        shadeLeft.frame = CGRect(x: 0, y: 0, width: rect.minX, height: h)
        shadeRight.frame = CGRect(x: rect.maxX, y: 0, width: bounds.width - rect.maxX, height: h)
        upper.frame = CGRect(x: rect.minX + 5, y: 0, width: max(0, rect.width - 10), height: 3)
        lower.frame = upper.frame.offsetBy(dx: 0, dy: h - 3)
        left.frame = CGRect(x: rect.minX, y: 0, width: 14, height: h)
        right.frame = CGRect(x: rect.maxX - 14, y: 0, width: 14, height: h)
        for handle in [left, right] {
            handle.subviews.first?.frame = CGRect(x: 5.75, y: h / 2 - 9, width: 2.5, height: 18)
        }
        updatePlayback(playbackTime)
    }

    func updatePlayback(_ time: TimeInterval?) {
        playbackTime = time
        playhead.isHidden = time == nil
        guard let time, let track else { return }
        playhead.frame = CGRect(x: track.playhead(time) - 1.25, y: 4, width: 2.5, height: max(8, bounds.height - 8))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan else { return true }
        let offset = pan.translation(in: self)
        return abs(offset.x) >= abs(offset.y) && track?.target(at: pan.location(in: self).x - offset.x) != nil
    }

    @objc private func scrub(_ gesture: UIPanGestureRecognizer) {
        let delta = gesture.translation(in: self).x
        switch gesture.state {
        case .began:
            begin(at: gesture.location(in: self).x - delta)
            update(translation: delta)
        case .changed: update(translation: delta)
        case .ended:
            update(translation: delta)
            finish()
        case .cancelled, .failed: finish()
        default: break
        }
    }

    func begin(at x: CGFloat) {
        guard drag == nil, let session, !session.isGenerating, let track, let target = track.target(at: x) else { return }
        drag = (track, target)
        session.beginTimelineScrub()
    }

    func update(translation: CGFloat) {
        guard let drag, let session else { return }
        let range = drag.track.update(drag.target, translation: translation)
        session.timeRange = range
        session.scrubTimeline(to: drag.target == .end ? range.end : range.start)
        setNeedsLayout()
    }

    func finish() {
        guard drag != nil, let session else { return }
        drag = nil
        session.endTimelineScrub(timeRange: session.timeRange)
    }

    func detach() {
        finish()
        session = nil
        updatePlayback(nil)
    }
}
