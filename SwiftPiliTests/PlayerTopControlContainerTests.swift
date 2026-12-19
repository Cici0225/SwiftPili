import Testing
import SwiftUI
import UIKit
@testable import SwiftPili

@MainActor
struct PlayerTopControlContainerTests {
    @Test func controlsDisplayRefreshesAfterFullscreenTransition() {
        var env = AppServiceEnvironment()
        env.appSceneID = UUID()
        env.colorScheme = .light
        let initial = PlayerControlsDisplay(env, motion: .init(reduceMotion: false, prefersCrossFade: false))
        let scene = UUID()
        env.appSceneID = scene
        env.colorScheme = .dark
        env.isEnabled = false
        env.locale = Locale(identifier: "zh-Hans")
        let updated = PlayerControlsDisplay(env, motion: .init(reduceMotion: true, prefersCrossFade: true))
        #expect(initial.sceneID != updated.sceneID && updated.sceneID == scene)
        #expect(updated.accent.cgColor == env.resolve(.biliAccent).cgColor)
        #expect(updated.motion.reduceMotion && updated.motion.prefersCrossFade)
        #expect(updated.accessibilityEnabled == env.accessibilityEnabled)
        #expect(!updated.enabled && updated.localeIdentifier == env.locale.identifier)
    }

    @Test func controlsDisplayActivityFollowsSceneActivity() {
        var env = AppServiceEnvironment()
        #expect(env.isSceneActive && PlayerControlsDisplay(env).active)
        env.isSceneActive = false
        #expect(!PlayerControlsDisplay(env).active)
    }

    @Test func resetCannotReleaseReplacementHoldOnSameLease() async {
        let window = UIWindow(frame: .zero)
        let old = PlayerTopControlContainer(frame: .zero)
        let replacement = PlayerTopControlContainer(frame: .zero)
        var closed: [PlayerTopControlContainer.Panel] = []
        var holds: [Bool] = []
        let panels = PlayerTopControlContainer.Panels(
            fullscreen: false, enabled: true, queueGone: false,
            danmaku: true, subtitles: false, playlist: false,
            ownsControls: { true }, close: { closed.append($0) }, hold: { holds.append($0) },
            scope: .init(player: ObjectIdentifier(window), lease: .init(owner: "video", generation: 1)))
        old.updatePanels(panels)
        window.addSubview(old)
        old.reset()
        replacement.updatePanels(panels)
        window.addSubview(replacement)
        await old.panelUpdate?.value
        #expect(closed.isEmpty && holds.isEmpty)
        replacement.reset()
        await replacement.panelUpdate?.value
        #expect(closed == [.playlist, .danmaku, .subtitles])
        #expect(holds == [false])
    }

    @Test func panelChangesPreserveRemainingHoldAndClearOnFullscreenSwitch() async {
        let window = UIWindow(frame: .zero)
        let view = PlayerTopControlContainer(frame: .zero)
        window.addSubview(view)
        var closed: [PlayerTopControlContainer.Panel] = []
        var holds: [Bool] = []
        var panels = PlayerTopControlContainer.Panels(
            fullscreen: false, enabled: true, queueGone: false,
            danmaku: true, subtitles: true, playlist: true,
            ownsControls: { true }, close: { closed.append($0) }, hold: { holds.append($0) })
        view.updatePanels(panels)
        panels.enabled = false
        panels.queueGone = true
        view.updatePanels(panels)
        await view.panelUpdate?.value
        #expect(closed == [.danmaku, .playlist])
        #expect(holds == [true])
        closed.removeAll()
        panels.fullscreen = true
        view.updatePanels(panels)
        await view.panelUpdate?.value
        #expect(closed == [.danmaku, .subtitles, .playlist])
        #expect(holds == [true, false])
        view.removeFromSuperview()
        await view.panelUpdate?.value
        #expect(holds == [true, false, false])
    }

    @Test func transientDetachAndRepeatedResetRespectOwnership() async {
        let window = UIWindow(frame: .zero)
        let view = PlayerTopControlContainer(frame: .zero)
        var closed: [PlayerTopControlContainer.Panel] = []
        view.updatePanels(.init(fullscreen: false, enabled: true, queueGone: false,
                                danmaku: true, subtitles: true, playlist: true,
                                ownsControls: { false }, close: { closed.append($0) },
                                hold: { _ in Issue.record("Unexpected hold change") }))
        window.addSubview(view)
        view.removeFromSuperview()
        window.addSubview(view)
        await view.panelUpdate?.value
        #expect(closed.isEmpty)
        view.removeFromSuperview()
        view.reset()
        view.reset()
        await view.panelUpdate?.value
        #expect(closed == [.playlist])
    }

    @Test func nativeMoreSharesExpansionAndMirrorsWithoutReplacingButton() throws {
        let layout = PlayerTopControlContainer.Layout(fullscreen: true, top: 8, horizontal: 24)
        let view = PlayerTopControlContainer(frame: CGRect(x: 0, y: 0, width: 390, height: layout.height))
        view.semanticContentAttribute = .forceLeftToRight
        view.configure(layout, content: .init(), compactTools: [])
        var states: [Bool] = []
        view.bindMore { _, expanded in states.append(expanded) }
        view.layoutIfNeeded()
        let button = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.more" })
        #expect(button.frame.maxX == view.row.frame.maxX)
        view.bounds.size.width = layout.expansionWidth
        view.layoutIfNeeded()
        #expect(states == [false, true])
        view.semanticContentAttribute = .forceRightToLeft
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(button.frame.minX == view.row.frame.minX)
        let point = CGPoint(x: button.center.x, y: button.center.y)
        #expect(view.hitTest(point, with: nil) === button)
        view.reset()
        #expect(button.isHidden)
        #expect(view.hitTest(point, with: nil) !== button)
    }

    @Test func nativeControlsRebindWithoutPlaybackOwnership() throws {
        let host = PlayerControlsContainer(frame: CGRect(x: 0, y: 0, width: 390, height: 220))
        let panels = PlayerMorePanelController()
        let input = PlayerControlsInput(
            player: .shared, owner: "test-controls", isCurrentOwner: false, screenLease: nil,
            presentationReceipt: nil, fullscreenHostIdentity: nil, gestureDisplay: PlayerGestureDisplay(),
            liveQualityControl: nil, pageNavigationActions: nil, showsAnimeOptions: false,
            chromeInsets: .zero, transportPlacement: .playerBottomEdge, suppressTransportRow: false,
            danmakuPanelPresented: .constant(false), subtitlePanelPresented: .constant(false),
            showSponsorBlock: .constant(false), playlistPanelPresented: .constant(false))
        var display = PlayerControlsDisplay(sceneID: nil, active: false, scale: 2, accent: .orange,
            motion: .current, accessibilityEnabled: false, localeIdentifier: "en_US")
        host.bind(input, display: display, panels: panels)
        let top = try #require(host.top)
        display.enabled = false
        host.bind(input, display: display, panels: panels)
        #expect(host.top === top)
        #expect(!host.isUserInteractionEnabled)
        host.reset()
        #expect(host.top == nil)
    }

    @Test func combinedChromeResizesBothBarsAndRemovesTopOnReset() {
        let host = PlayerControlsContainer(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let top = host.installTop(height: 52)
        host.layoutIfNeeded()
        #expect(host.bottom.frame == host.bounds)
        #expect(top.frame == CGRect(x: 0, y: 0, width: 320, height: 52))
        #expect(host.subviews.last === top)

        host.bounds.size = CGSize(width: 844, height: 390)
        let resized = host.installTop(height: 64)
        host.layoutIfNeeded()
        #expect(resized === top)
        #expect(host.bottom.frame == host.bounds)
        #expect(top.frame == CGRect(x: 0, y: 0, width: 844, height: 64))
        host.reset()
        #expect(top.superview == nil)
        #expect(host.top == nil)
    }

    @Test func resizeRespectsInsetsAndPassesThroughPadding() {
        let layout = PlayerTopControlContainer.Layout(fullscreen: false, top: 8, horizontal: 12)
        let view = PlayerTopControlContainer(frame: CGRect(x: 0, y: 0, width: 390, height: layout.height))
        view.configure(layout, content: .init(), compactTools: [])
        view.layoutIfNeeded()
        #expect(view.row.frame == CGRect(x: 12, y: 8, width: 366, height: 44))
        #expect(view.hitTest(CGPoint(x: 25, y: 4), with: nil) == nil)
        #expect(layout.expansionWidth == 540)
        view.bounds.size.width = 540
        view.layoutIfNeeded()
        #expect(view.row.frame.width == 516)

        let fullscreen = PlayerTopControlContainer.Layout(fullscreen: true, top: 8, horizontal: 60)
        view.configure(fullscreen, content: .init(), compactTools: [])
        view.layoutIfNeeded()
        #expect(view.row.frame.width == 420)
        #expect(fullscreen.expansionWidth > view.bounds.width)
    }
}
