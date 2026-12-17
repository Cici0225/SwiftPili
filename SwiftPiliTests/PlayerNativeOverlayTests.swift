import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native player overlays")
struct PlayerNativeOverlayTests {
    private func mount(_ view: UIView) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.addSubview(view)
        window.isHidden = false
        return window
    }

    @Test func captionsRespectDirectionalAvoidanceAndReuseTextAcrossPaddingChanges() throws {
        let view = PlayerSubtitleOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.semanticContentAttribute = .forceLeftToRight
        let text = PlayerSubtitleOverlayView.Caption(primary: "First", secondary: "Second",
            fullscreen: true, scale: .standard, background: .solidBox, opacity: 1)
        let padding = PlayerSubtitleLayoutPadding(avoidsPortraitAlwaysOnChrome: true,
                                                   leading: 20, trailing: 64, bottom: 254)
        view.render(text, padding: padding)
        view.layoutIfNeeded()
        let caption = view.caption
        let labels = caption.subviews.compactMap { $0 as? UILabel }
        let first = try #require(labels.first)
        #expect(labels.compactMap(\.text) == ["First", "Second"])
        #expect(!view.isUserInteractionEnabled && !view.accessibilityElementsHidden)
        #expect(view.hitTest(caption.center, with: nil) == nil)
        #expect(caption.frame.midX == 173 && caption.frame.maxY == 590)
        view.semanticContentAttribute = .forceRightToLeft
        view.render(text, padding: .init(avoidsPortraitAlwaysOnChrome: true, leading: 20, trailing: 64, bottom: 264))
        view.layoutIfNeeded()
        #expect(caption.frame.midX == 217 && caption.frame.maxY == 580)
        #expect(caption.subviews.first === first && first.text == "First")
        view.render(.init(primary: " ", secondary: nil, fullscreen: false, scale: .large,
                          background: .translucentBox, opacity: 0.6), padding: padding)
        #expect(caption.isHidden && labels.allSatisfy { $0.attributedText == nil })
    }

    @Test func subtitleTranslationOnlyViewportFollowsWindowAndPriority() async throws {
        let overlay = PlayerSubtitleOverlayView(frame: .zero)
        let host = SubtitleTranslationHost()
        let player = PlayerViewModel.shared
        let window = try mount(overlay)
        defer { overlay.unbind(); window.isHidden = true }
        overlay.bind(player: player, presentation: .init(), reduceMotion: true,
                     translation: host, translationOnlyPriority: 1)
        await overlay.initialTask?.value
        let registration = host.id
        #expect(host.service === player.session.subtitleTranslationService)
        overlay.bind(player: player, presentation: .init(), reduceMotion: true,
                     translation: host, translationOnlyPriority: 2)
        await overlay.initialTask?.value
        #expect(host.id == registration)
        #expect(overlay.caption.isHidden && !overlay.isUserInteractionEnabled)
        overlay.removeFromSuperview()
        #expect(host.service == nil && host.id != registration)
    }

    @Test func subtitleViewportCancelsPendingRefreshOnDetachAndUnbind() async throws {
        let overlay = PlayerSubtitleOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 310))
        let window = try mount(overlay)
        defer { overlay.unbind(); window.isHidden = true }
        let translation = SubtitleTranslationHost()
        overlay.bind(player: .shared, presentation: .init(fullscreenSurface: false), reduceMotion: true,
                     translation: translation)
        let pending = try #require(overlay.initialTask)
        overlay.removeFromSuperview()
        await pending.value
        #expect(pending.isCancelled && overlay.caption.isHidden && translation.service == nil)
        window.addSubview(overlay)
        let remounted = try #require(overlay.initialTask)
        overlay.unbind()
        await remounted.value
        #expect(remounted.isCancelled && overlay.caption.isHidden && translation.service == nil)
        #expect(overlay.initialTask == nil)
    }

    @Test func translationElectionSurvivesPriorityChangesRetryAndRebinding() async throws {
        let service = SystemSubtitleTranslationService()
        service.configure(enabled: true, targetLanguage: .chineseSimplified, primaryTrackID: "en",
                          primaryCues: [], explicitSourceHint: "en", focusTime: 0)
        let original = try #require(service.sessionKey)
        let inline = SubtitleTranslationHost()
        let fullscreen = SubtitleTranslationHost()
        let settings = SubtitleTranslationHost()
        defer { settings.unbind(); fullscreen.unbind(); inline.unbind() }
        inline.bind(service: service, priority: 0)
        #expect(inline.activeKey == original)
        fullscreen.bind(service: service, priority: 1)
        settings.bind(service: service, priority: 2)
        #expect(service.activeHostID == settings.id && settings.activeKey == original)
        for _ in 0..<20 where inline.activeKey != nil || fullscreen.activeKey != nil { await Task.yield() }
        #expect(inline.activeKey == nil && fullscreen.activeKey == nil)
        settings.unbind()
        #expect(service.activeHostID == fullscreen.id)
        fullscreen.bind(service: service, priority: 0)
        inline.bind(service: service, priority: 0)
        // The unchanged inline registration must not jump ahead on every subtitle cue.
        #expect(service.activeHostID == fullscreen.id)
        service.retry()
        for _ in 0..<20 where fullscreen.activeKey != service.sessionKey { await Task.yield() }
        #expect(fullscreen.activeKey == service.sessionKey && fullscreen.activeKey != original)
        let retired = fullscreen.id
        service.retry()
        let replacement = SystemSubtitleTranslationService()
        fullscreen.bind(service: replacement, priority: 1)
        await Task.yield()
        #expect(service.activeHostID == inline.id && replacement.activeHostID == fullscreen.id)
        #expect(fullscreen.id != retired && fullscreen.activeKey == nil)
        fullscreen.unbind()
        #expect(replacement.activeHostID == nil)
    }

    @Test func statsObserveLiveDefaultsOnlyWhileMountedAndIgnoreThemForSnapshots() async throws {
        let name = "SwiftPiliTests.Overlay.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let overlay = PlayerStatsOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 310))
        let window = try mount(overlay)
        defer { overlay.unbind(); window.isHidden = true }
        let gestures = PlayerGestureDisplay()
        func bind(_ snapshot: PlayerStatsDisplaySnapshot? = nil) {
            overlay.bind(player: .shared, gestureDisplay: gestures, currentOwner: false, snapshot: snapshot,
                         insets: .zero, defaults: defaults, onPanelBounds: nil)
        }
        func setFlags(_ enabled: Bool) {
            defaults.set(enabled, forKey: "debug_logging_enabled")
            defaults.set(enabled, forKey: MultiConnectionFeatureGate.defaultsKey)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        }
        setFlags(false)
        bind()
        await overlay.initialTask?.value
        #expect(overlay.options?.diagnostics == false && overlay.options?.multiConnection == false)
        setFlags(true)
        for _ in 0..<20 where overlay.options?.multiConnection != true { await Task.yield() }
        #expect(overlay.options?.diagnostics == true && overlay.options?.multiConnection == true)
        overlay.removeFromSuperview()
        setFlags(false)
        await Task.yield()
        #expect(overlay.options?.diagnostics == true && overlay.panel.isHidden)
        window.addSubview(overlay)
        await overlay.initialTask?.value
        #expect(overlay.options?.diagnostics == false && overlay.options?.multiConnection == false)
        let frozen = options("frozen")
        bind(frozen.snapshot)
        setFlags(true)
        await overlay.initialTask?.value
        #expect(overlay.options?.snapshot == frozen.snapshot && overlay.options?.diagnostics == false)
        overlay.unbind()
        #expect(overlay.options == nil && overlay.panel.isHidden)
    }

    private func options(_ resolution: String, fullscreen: Bool = false) -> PlayerStatsOverlayView.Options {
        var stats = PlaybackStats()
        stats.resolution = resolution
        stats.codec = "HEVC"
        let snapshot = PlayerStatsDisplaySnapshot(stats: stats, status: .init(), mode: .offline,
            enabled: false, diagnostics: false, fullscreen: fullscreen, bufferedAhead: 3.25)
        return .init(currentOwner: true, multiConnection: false, diagnostics: false, snapshot: snapshot)
    }

    @Test func statsUseViewportHeightAndReportOnlyChangedWindowCoordinates() async throws {
        let overlay = PlayerStatsOverlayView(frame: CGRect(x: 19, y: 42, width: 360, height: 260))
        overlay.semanticContentAttribute = .forceLeftToRight
        let window = try mount(overlay)
        defer { overlay.unbind(); window.isHidden = true }
        let gestures = PlayerGestureDisplay()
        let insets = PlayerChromeInsets(top: 5, bottom: 12, horizontal: 17)
        let config = options("1280x720")
        var frames: [CGRect] = []
        overlay.bind(player: .shared, gestureDisplay: gestures, options: config, insets: insets) { frames.append($0) }
        await overlay.initialTask?.value
        overlay.layoutIfNeeded()
        await overlay.boundsTask?.value
        let panel = overlay.panel
        let label = try #require(panel.subviews.compactMap { $0 as? UILabel }.first)
        #expect(label.font.pointSize == 10 && label.accessibilityTraits.contains(.header))
        #expect(panel.frame.minX == 25 && panel.frame.minY == 13)
        #expect(frames == [panel.convert(panel.bounds, to: window)])
        #expect(overlay.hitTest(panel.center, with: nil) == nil)
        #expect(!overlay.accessibilityElementsHidden)
        for _ in 0..<12 {
            overlay.bind(player: .shared, gestureDisplay: gestures, options: config, insets: insets) { frames.append($0) }
            overlay.layoutIfNeeded()
        }
        await overlay.boundsTask?.value
        #expect(frames.count == 1)
        overlay.center.x += 8
        overlay.layoutIfNeeded()
        await overlay.boundsTask?.value
        #expect(frames.count == 2 && frames.last == panel.convert(panel.bounds, to: window))
        overlay.frame.size.height = 259
        overlay.layoutIfNeeded()
        await overlay.boundsTask?.value
        #expect(panel.subviews.first === label && label.font.pointSize == 8)
        #expect(frames.count == 3 && frames.last == panel.convert(panel.bounds, to: window))
    }

    @Test func replacingSourceOrRemovingViewCancelsPendingBoundsDelivery() async throws {
        let overlay = PlayerStatsOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 310))
        overlay.semanticContentAttribute = .forceLeftToRight
        let window = try mount(overlay)
        defer { overlay.unbind(); window.isHidden = true }
        let gestures = PlayerGestureDisplay()
        var events: [String] = []
        overlay.bind(player: .shared, gestureDisplay: gestures, options: options("old"), insets: .zero) { _ in
            events.append("old")
        }
        await overlay.initialTask?.value
        events.removeAll()
        overlay.center.x += 12
        overlay.layoutIfNeeded()
        let retired = try #require(overlay.boundsTask)
        let next = options("new", fullscreen: true)
        overlay.bind(player: .shared, gestureDisplay: gestures, options: next, insets: .zero) { _ in
            events.append("replaced")
        }
        #expect(retired.isCancelled)
        overlay.bind(player: .shared, gestureDisplay: gestures, options: next, insets: .zero) { _ in
            events.append("current")
        }
        await overlay.initialTask?.value
        overlay.layoutIfNeeded()
        await overlay.boundsTask?.value
        #expect(events == ["current"] && overlay.panel.frame.minX == 0)
        let labels = overlay.panel.subviews.compactMap { $0 as? UILabel }
        #expect(labels.contains { $0.accessibilityValue == "new" })
        #expect(!labels.contains { $0.accessibilityValue == "old" })
        overlay.center.y += 15
        overlay.layoutIfNeeded()
        let detached = try #require(overlay.boundsTask)
        overlay.removeFromSuperview()
        await detached.value
        #expect(detached.isCancelled && events == ["current"] && overlay.panel.isHidden)
    }
}
