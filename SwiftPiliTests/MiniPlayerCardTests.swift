import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct MiniPlayerCardTests {
    @Test func cardScalesOnlyWhenNeitherPaneFits() {
        typealias Layout = InAppMiniPlayerLayoutPolicy
        let card = CGSize(width: 200, height: 112)
        let usable = CGRect(x: 12, y: 20, width: 320, height: 320)
        let fold = CGRect(x: 162, y: 0, width: 20, height: 380)
        let fit = Layout.fittingCard(card, usable: usable, division: fold)
        #expect(fit == CGSize(width: 150, height: 84))
        #expect(Layout.fittingCard(card, usable: usable, division: nil) == card)
        #expect(Layout.fittingCard(card, usable: usable, division: fold.offsetBy(dx: 80, dy: 0)) == card)
        let horizontal = CGRect(x: 0, y: 100, width: 400, height: 140)
        #expect(Layout.fittingCard(card, usable: usable, division: horizontal).height <= 100)
    }
    @Test func dockAvoidsVerticalDivisionWithinSafeLimits() {
        typealias Layout = InAppMiniPlayerLayoutPolicy
        let limits = Layout.SafeCenterBounds(minX: 110, maxX: 690, minY: 80, maxY: 520)
        let fold = CGRect(x: 380, y: 0, width: 40, height: 600)
        func dock(_ x: CGFloat) -> CGFloat {
            Layout.avoidingDivision(CGPoint(x: x, y: 80), division: fold,
                                    cardSize: CGSize(width: 200, height: 112), limits: limits).x
        }
        #expect(dock(390) == 280)
        #expect(dock(410) == 520)
        #expect(dock(110) == 110)
    }

    @Test func dockAvoidsHorizontalDivisionWithoutChangingTheStoredAnchor() {
        typealias Layout = InAppMiniPlayerLayoutPolicy
        let fold = CGRect(x: 0, y: 380, width: 600, height: 40)
        let limits = Layout.SafeCenterBounds(minX: 90, maxX: 510, minY: 150, maxY: 650)
        let card = CGSize(width: 112, height: 200)
        func dock(_ y: CGFloat, _ region: CGRect?) -> CGPoint {
            Layout.avoidingDivision(CGPoint(x: 510, y: y), division: region, cardSize: card, limits: limits)
        }
        #expect(dock(390, fold) == CGPoint(x: 510, y: 280))
        #expect(dock(410, fold) == CGPoint(x: 510, y: 520))
        #expect(dock(410, nil) == CGPoint(x: 510, y: 410))
        #expect(dock(220, fold.offsetBy(dx: 0, dy: -160)).y == 360)
    }

    private let owner = PlayerOwnerLease(owner: "mini", generation: 1)

    private func configure(_ view: MiniPlayerCardView, mode: PlayerMode = .vod,
                           playing: Bool = false, title: String = "",
                           reducedMotion: Bool = true,
                           action: @escaping (MiniPlayerCardView.Action) -> Void = { _ in }) {
        let session = PlayerSessionState()
        session.isPlaying = playing
        let clock = PlaybackClockState()
        clock.duration = 100
        clock.mediaTime = 20
        let playback = MiniPlayerCardView.Playback(session: session, clock: clock, coverURL: nil, pipActive: false)
        view.configure(.init(owner: owner, title: title, mode: mode, playback: playback,
                             accent: .orange, glassBorder: .white, cardBorder: .black,
                             reduceMotion: reducedMotion, reducesGeometry: reducedMotion, reduceTransparency: true),
                       surface: nil, clock: clock, resolveTime: { $0 + 5 }, action: action)
        view.layoutIfNeeded()
    }

    @Test func coverAndSpinnerFollowFirstFramePiPAndPlaybackIntent() {
        let session = PlayerSessionState()
        let clock = PlaybackClockState()
        func snapshot(pip: Bool = false) -> MiniPlayerCardView.Playback {
            .init(session: session, clock: clock, coverURL: "cover", pipActive: pip)
        }
        clock.isBuffering = true
        session.playbackIntent = .playing
        #expect(snapshot().coverURL == "cover" && snapshot().buffering)
        session.hasRenderedFirstFrame = true
        session.playbackIntent = .pausedByUser
        #expect(snapshot().coverURL == nil && !snapshot().buffering)
        session.playbackIntent = .pausedBySystem
        #expect(snapshot(pip: true).coverURL == "cover" && !snapshot(pip: true).buffering)
        session.playbackIntent = .playing
        clock.isBuffering = false
        #expect(!snapshot().buffering)
    }

    @Test func tapsRouteExclusivelyAndReuseReplacesActions() throws {
        let view = MiniPlayerCardView(frame: CGRect(x: 0, y: 0, width: 196, height: 110))
        view.semanticContentAttribute = .forceLeftToRight
        var actions: [MiniPlayerCardView.Action] = []
        configure(view) { actions.append($0) }
        let close = try #require(view.hitTest(CGPoint(x: 153, y: 43), with: nil) as? UIButton)
        let play = try #require(view.hitTest(CGPoint(x: 153, y: 67), with: nil) as? UIButton)
        let restore = try #require(view.hitTest(CGPoint(x: 98, y: 55), with: nil) as? UIButton)
        #expect(view.hitTest(.zero, with: nil) == nil)
        #expect(close.bounds.size == CGSize(width: 44, height: 44) && play.bounds.size == close.bounds.size)
        #expect(play.accessibilityLabel == String(localized: "Play"))
        #expect(restore.accessibilityLabel == String(localized: "In-App Mini Player"))
        #expect(restore.accessibilityHint == String(localized: "Double tap to return to player"))
        #expect(view.shouldGroupAccessibilityChildren && !view.isAccessibilityElement)
        #expect([restore, close, play].allSatisfy { $0.isAccessibilityElement && $0.accessibilityTraits.contains(.button) })
        for button in [close, play, restore] { button.sendActions(for: .touchUpInside) }
        #expect(actions == [.close, .togglePlayback, .restore])
        var replacement: [MiniPlayerCardView.Action] = []
        configure(view) { replacement.append($0) }
        play.sendActions(for: .touchUpInside)
        view.reset()
        #expect(view.accessibilityElementsHidden)
        for button in [close, play, restore] { button.sendActions(for: .touchUpInside) }
        #expect(replacement == [.togglePlayback] && actions.count == 3)
        configure(view, playing: true, title: "Next")
        #expect(!view.accessibilityElementsHidden && restore.accessibilityLabel == "Next")
        #expect(play.accessibilityLabel == String(localized: "Pause"))
    }

    @Test func interruptedDragIgnoresOldTranslationsButSwipeKeepsReleasePosition() {
        var drag = MiniPlayerCardDrag.idle
        let initial = CGSize(width: -60, height: 12)
        drag.update(initial)
        #expect(drag.isDragging && drag.offset == initial)
        drag = .cancelled
        drag.update(CGSize(width: -400, height: 24))
        #expect(!drag.isDragging && drag.offset == .zero)
        drag = .idle
        drag.update(initial)
        #expect(drag.isDragging)
        drag = .swiping(initial)
        drag.update(.zero)
        #expect(!drag.isDragging && drag.offset == initial)
    }

    @Test func panVelocityProjectsOutwardFlickButNotSlowRelease() {
        let delta = CGSize(width: 32, height: 0)
        func release(_ velocity: CGPoint) -> InAppMiniPlayerLayoutPolicy.ReleaseAction {
            InAppMiniPlayerLayoutPolicy.resolveRelease(
                anchorCenter: CGPoint(x: 280, y: 400), translation: delta,
                predictedEndTranslation: MiniPlayerCardDrag.predictedEndTranslation(delta, velocity: velocity),
                cardSize: CGSize(width: 196, height: 110), containerSize: CGSize(width: 390, height: 800),
                safeArea: .zero, topBarClearance: 0, bottomBarClearance: 0, horizontalMargin: 12,
                snapsHorizontallyToCorners: true
            )
        }
        #expect(release(.zero) == .snap(.init(edge: .trailing, progress: 0.5)))
        #expect(release(CGPoint(x: 800, y: 0)) == .dismiss(.trailing))
    }

    @Test func departureSnapshotImmediatelyStopsInteractionAndScalesOut() {
        let snapshot = UIView(frame: CGRect(x: 0, y: 0, width: 196, height: 110))
        MiniPlayerCardView.animateDeparture(snapshot) {}
        #expect(!snapshot.isUserInteractionEnabled)
        #expect(snapshot.accessibilityElementsHidden)
        #expect(snapshot.alpha == 0)
        #expect(snapshot.transform == CGAffineTransform(scaleX: 0.86, y: 0.86))
    }

    @Test func normalMotionDragScalesAndFadesBeforeLeadingDismissal() {
        let card = MiniPlayerCardView(frame: CGRect(x: 0, y: 0, width: 196, height: 110))
        configure(card, reducedMotion: false)
        card.applyDragFeedback(edgeProgress: 0)
        #expect(card.transform.a == 1.02)
        card.applyDragFeedback(edgeProgress: 1)
        #expect(abs(card.transform.a - 0.9588) < 0.0001)
        #expect(abs(card.alpha - 0.58) < 0.0001)
        let start = card.center.x
        card.animateDismissal(direction: .leading) {}
        #expect(card.center.x == start - 268)
        #expect(card.alpha == 0)
        #expect(card.transform == CGAffineTransform(scaleX: 0.92, y: 0.92))
    }

    @Test func reducedMotionKeepsDragOpacityAndResetsDismissalForReuse() {
        let card = MiniPlayerCardView(frame: CGRect(x: 0, y: 0, width: 196, height: 110))
        configure(card)
        card.applyDragFeedback(edgeProgress: 1)
        #expect(abs(card.alpha - 0.58) < 0.001 && card.transform.isIdentity)
        var completed = false
        card.animateDismissal(direction: .leading) { completed = true }
        #expect(completed && !card.isUserInteractionEnabled && card.accessibilityElementsHidden)
        card.reset()
        configure(card)
        #expect(card.isUserInteractionEnabled && !card.accessibilityElementsHidden)
        #expect(card.alpha == 1 && card.transform.isIdentity)
    }

    @Test func shortCardKeepsTargetsSeparateAtMidline() throws {
        let view = MiniPlayerCardView(frame: CGRect(x: 0, y: 0, width: 128, height: 72))
        view.semanticContentAttribute = .forceLeftToRight
        configure(view)
        let close = try #require(view.hitTest(CGPoint(x: 106, y: 35), with: nil) as? UIButton)
        let play = try #require(view.hitTest(CGPoint(x: 106, y: 37), with: nil) as? UIButton)
        #expect(close.accessibilityLabel == String(localized: "Close mini player"))
        #expect(play.accessibilityLabel == String(localized: "Play"))
        #expect(close.frame.maxY == play.frame.minY)
    }

    @Test func liveToOfflineMirrorsControlsAndRestoresPassiveStrip() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 116, height: 196))
        let view = MiniPlayerCardView(frame: CGRect(x: 0, y: 0, width: 116, height: 196))
        view.semanticContentAttribute = .forceRightToLeft
        window.addSubview(view)
        configure(view, mode: .live, playing: true, title: "Stream")
        let children = view.subviews.flatMap(\.subviews)
        let badge = try #require(children.compactMap { $0 as? PlayerHUDCapsule }.first)
        let bar = try #require(children.compactMap { $0 as? CompactSeekBar }.first)
        let spinner = try #require(children.compactMap { $0 as? PlayerBufferingView }.first)
        let pause = try #require(view.hitTest(CGPoint(x: 22, y: 174), with: nil) as? UIButton)
        let disc = try #require(pause.subviews.compactMap { $0 as? UIVisualEffectView }.first)
        #expect(!badge.isHidden && badge.frame.maxX == 110 && badge.frame.minY == 6)
        #expect(badge.isAccessibilityElement && badge.accessibilityLabel == String(localized: "LIVE"))
        #expect(pause.accessibilityLabel == String(localized: "Pause"))
        #expect(disc.bounds.width == 28 && disc.frame.minX == 6 && disc.frame.maxY == 38)
        #expect(bar.isHidden && spinner.center == CGPoint(x: 58, y: 98))
        #expect(view.hitTest(badge.center, with: nil)?.accessibilityLabel == "Stream")
        configure(view, mode: .offline)
        #expect(badge.isHidden && disc.frame.maxY == 36)
        #expect(!bar.isHidden && bar.accessibilityValue == "25%")
        #expect(bar.transform == CGAffineTransform(scaleX: -1, y: 1))
        #expect(bar.frame == CGRect(x: 0, y: 193.5, width: 116, height: 2.5))
        #expect(!bar.isUserInteractionEnabled && !bar.isAccessibilityElement)
        #expect(view.hitTest(bar.center, with: nil)?.accessibilityLabel == String(localized: "In-App Mini Player"))
        view.removeFromSuperview()
        #expect(bar.isHidden && !bar.isAccessibilityElement)
        window.addSubview(view)
        #expect(!bar.isHidden)
        view.semanticContentAttribute = .forceLeftToRight
        view.bounds.size = CGSize(width: 196, height: 110)
        view.layoutIfNeeded()
        #expect(bar.transform.isIdentity && bar.frame == CGRect(x: 0, y: 107.5, width: 196, height: 2.5))
        #expect(disc.frame.minX == 10 && pause.frame.maxX == 196)
        #expect(spinner.center == CGPoint(x: 98, y: 55))
        configure(view, mode: .live)
        #expect(bar.isHidden && !badge.isHidden)
        #expect(!bar.isAccessibilityElement && !bar.isUserInteractionEnabled)
    }

    @Test func progressClampsResolvedTimeAndIgnoresQueuedSamplesAfterRebinding() async {
        let progress = MiniPlayerCardProgress()
        let clock = PlaybackClockState()
        clock.duration = 0
        progress.bind(clock: clock, owner: owner, resolve: { $0 })
        #expect(progress.bar.isHidden)
        clock.duration = 100
        clock.mediaTime = 10
        let next = PlayerOwnerLease(owner: owner.owner, generation: 2)
        var samples = 0
        progress.bind(clock: clock, owner: next) { time in
            samples += 1
            return time - 20
        }
        await Task.yield()
        #expect(samples == 1 && progress.bar.accessibilityValue == "0%")
        clock.mediaTime = 140
        for _ in 0..<20 where samples == 1 { await Task.yield() }
        #expect(samples == 2 && progress.bar.accessibilityValue == "100%")
        clock.mediaTime = 30
        progress.reset()
        await Task.yield()
        #expect(samples == 2 && progress.bar.isHidden)
    }
}
