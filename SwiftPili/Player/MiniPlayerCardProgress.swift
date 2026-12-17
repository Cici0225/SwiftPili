import Observation
import UIKit

/// Keep clock ticks local to the passive strip, away from surface binding and card gestures.
@MainActor
final class MiniPlayerCardProgress {
    let bar = CompactSeekBar()
    private var clock: PlaybackClockState?
    private var owner: PlayerOwnerLease?
    private var resolve: ((TimeInterval) -> TimeInterval)?
    private var observationID: UInt64 = 0
    private var fraction: Double?
    private var buffering = false
    private var accent: UIColor = .white
    private var reduceMotion = false

    init() {
        bar.isHidden = true
        bar.isUserInteractionEnabled = false
        bar.accessibilityElementsHidden = true
    }

    func layout(in box: CGRect, rtl: Bool) {
        // CompactSeekBar draws from x = 0. Only mirror the passive strip, not the video.
        let height: CGFloat = 2.5
        bar.bounds.size = CGSize(width: box.width, height: height)
        bar.center = CGPoint(x: box.midX, y: box.maxY - height / 2)
        bar.transform = rtl ? CGAffineTransform(scaleX: -1, y: 1) : .identity
    }

    func configure(buffering: Bool, accent: UIColor, reduceMotion: Bool) {
        guard self.buffering != buffering || self.accent != accent || self.reduceMotion != reduceMotion else { return }
        self.buffering = buffering
        self.accent = accent
        self.reduceMotion = reduceMotion
        render()
    }

    func bind(clock: PlaybackClockState, owner: PlayerOwnerLease,
              resolve: @escaping (TimeInterval) -> TimeInterval) {
        self.resolve = resolve
        guard self.clock !== clock || self.owner != owner else { return }
        self.clock = clock
        self.owner = owner
        observationID &+= 1
        sample(observationID)
    }

    func reset() {
        guard clock != nil else { return }
        observationID &+= 1
        clock = nil
        owner = nil
        resolve = nil
        fraction = nil
        render()
    }

    private func sample(_ id: UInt64) {
        guard id == observationID, let clock, let resolve else { return }
        fraction = withObservationTracking {
            let duration = clock.duration
            guard duration.isFinite, duration > 0 else { return nil }
            let time = resolve(clock.mediaTime)
            return time.isFinite ? min(max(time / duration, 0), 1) : 0
        } onChange: { [weak self] in
            Task { @MainActor in self?.sample(id) }
        }
        render()
    }

    private func render() {
        bar.isHidden = fraction == nil
        guard let fraction else {
            bar.reset()
            bar.isAccessibilityElement = false
            return
        }
        bar.configure(.init(progress: fraction, buffering: buffering, style: .mini,
                            accent: accent, reduceMotion: reduceMotion))
    }
}
