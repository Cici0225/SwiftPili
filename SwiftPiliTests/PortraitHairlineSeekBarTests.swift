import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PortraitHairlineSeekBarTests {
    @Test func hairlineEnergyFollowsWindowAndScrub() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let bar = PortraitHairlineSeekBar(frame: window.bounds)
        var updates: [Bool] = []
        let sampling = PortraitHairlineSeekBar.Sampling(
            generation: 1, live: nil, retain: false, allowed: false,
            interval: { _ in nil }, position: { _ in (0, 0) }, cancel: {},
            refreshEnergy: { _, seeking in updates.append(seeking) })
        var config = CompactSeekBar.Configuration(style: .portrait)
        bar.update(config, sampling: sampling, animated: false)
        #expect(bar.energyUpdate == nil)
        window.addSubview(bar)
        await bar.energyUpdate?.value
        #expect(updates == [false])

        config.scrubbing = true
        bar.update(config, sampling: sampling, animated: false)
        await bar.energyUpdate?.value
        #expect(updates == [false, true])

        config.scrubbing = false
        bar.update(config, sampling: sampling, animated: false)
        let pending = bar.energyUpdate
        bar.removeFromSuperview()
        await pending?.value
        #expect(updates == [false, true])
        #expect(bar.energyUpdate == nil)
        bar.reset()
    }

    @Test func staleCancellationPreservesNewDrag() {
        var scrub = PlayerBarScrub()
        let display = PlayerGestureDisplay()
        let source = PlayerBarScrub.Source(owner: "portrait", generation: 1, load: 1,
                                          backend: ObjectIdentifier(display), runtime: 1)
        _ = scrub.update(0.2, from: source, duration: 100, display: display)
        let first = scrub.interactionID
        _ = scrub.cancel(from: source, display: display)
        _ = scrub.update(0.6, from: source, duration: 100, display: display)
        let cancelled = scrub.cancelObserved(first, display: display)
        #expect(!cancelled)
        #expect(display.isSeeking && display.seekValue == 60)
        #expect(scrub.active == source)
    }

    @Test func hairlineSamplingFollowsWindow() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let bar = PortraitHairlineSeekBar(frame: window.bounds)
        var sampled = false
        var stopped = false
        bar.update(.init(style: .portrait), sampling: .init(
            generation: 1, live: "1 MB/s", retain: true, allowed: true,
            interval: { _ in 0.25 }, position: { active in
                sampled = active
                return (0.25, 0.5)
            }, cancel: { stopped = true }), animated: false)
        #expect(!sampled)
        window.addSubview(bar)
        #expect(sampled)
        bar.removeFromSuperview()
        #expect(stopped)
        bar.reset()
    }

    @Test func previewLayoutAndHitTesting() {
        let bar = PortraitHairlineSeekBar(frame: CGRect(x: 0, y: 0, width: 320, height: 24))
        bar.preview.configure(style: .portrait, target: 20, duration: 100, title: nil, image: nil,
                              aspect: 1.5, fullscreen: true, speed: 1, accent: .white)
        var config = CompactSeekBar.Configuration(scrubbing: true, prominent: false,
                                                 style: .portrait, reduceMotion: true)
        bar.configure(config, animated: false)
        bar.layoutIfNeeded()
        #expect(bar.track.frame == bar.bounds)
        #expect(bar.preview.alpha == 1)
        #expect(bar.preview.frame.maxY == bar.bounds.maxY - 28)
        #expect(bar.hitTest(bar.preview.center, with: nil) == nil)
        let touch = CGPoint(x: 160, y: 12)
        #expect(bar.hitTest(touch, with: nil) != nil)

        config.points = [0.2, 0.8]
        config.enabled = false
        bar.bounds.size.width = 360
        bar.configure(config, animated: false)
        bar.layoutIfNeeded()
        #expect(bar.preview.frame.midX == bar.bounds.midX)
        #expect(bar.preview.frame.maxY == bar.bounds.maxY - 34)
        #expect(bar.hitTest(touch, with: nil) == nil)

        config.scrubbing = false
        bar.configure(config, animated: false)
        #expect(bar.preview.alpha == 0)
    }
}
