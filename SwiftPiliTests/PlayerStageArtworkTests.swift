import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PlayerStageArtworkTests {
    private let landscape = CGSize(width: 390, height: 220)
    private let portrait = CGSize(width: 390, height: 844)

    @Test func nativeForegroundAppliesLatestFrameOnAttachAndClearsOnDetach() throws {
        let window = UIWindow(frame: CGRect(origin: .zero, size: landscape))
        let view = PlayerStageArtworkView(frame: window.bounds)
        let cover = PlayerStageCover(url: nil, viewport: nil, portraitImmersive: false)
        let image = UIGraphicsImageRenderer(size: portrait).image { _ in }
        func show(_ frame: PlayerStageFrame) {
            view.bindForeground(frame: frame, cover: cover, buffering: false, reports: false,
                                scale: 2, reduceMotion: true, showNetworkSpeed: false)
        }
        show(.still(image))
        window.addSubview(view)
        let still = try #require(view.subviews.first as? UIImageView)
        #expect(still.frame == window.bounds && still.image === image)
        #expect(view.hitTest(still.center, with: nil) == nil)
        view.removeFromSuperview()
        show(.none)
        window.addSubview(view)
        #expect(view.subviews.isEmpty && still.image == nil)
        let first = view.firstFrame()
        show(.still(image))
        #expect(first.superview == nil && view.subviews.count == 1)
        view.detach()
        view.removeFromSuperview()
        window.addSubview(view)
        #expect(view.subviews.isEmpty)
    }

    @Test func routeStillUsesOfferedWidthAndFixedHeight() {
        let view = PlayerStageArtworkView(frame: CGRect(origin: .zero, size: landscape))
        #expect(view.routeSize(width: 768, height: 220) == CGSize(width: 768, height: 220))
        #expect(view.routeSize(width: nil, height: 220) == landscape)
        #expect(view.routeSize(width: .infinity, height: -.infinity) == .zero)
    }

    @Test func frameSelectionOnlyReadsTheApplicableRoute() {
        let freeze = UIGraphicsImageRenderer(size: landscape).image { _ in }
        let outgoing = UIGraphicsImageRenderer(size: portrait).image { _ in }
        var reads: [String] = []
        func read(_ name: String, _ image: UIImage?) -> UIImage? {
            reads.append(name)
            return image
        }
        func resolve(owner: Bool, casting: Bool = false, unavailable: Bool = false) -> PlayerStageFrame {
            .resolve(isOwner: owner, casting: casting, unavailable: unavailable, rendered: true,
                     freeze: read("freeze", freeze), outgoing: read("outgoing", outgoing))
        }
        #expect(resolve(owner: true, casting: true) == .none)
        #expect(reads.isEmpty)
        #expect(resolve(owner: true) == .still(freeze))
        #expect(resolve(owner: false, unavailable: true) == .still(outgoing))
        #expect(reads == ["freeze", "outgoing"])
        #expect(PlayerStageFrame.resolve(isOwner: false, casting: false, unavailable: false, rendered: true,
                                         freeze: freeze, outgoing: nil) == .firstFrame)
        #expect(PlayerStageFrame.resolve(isOwner: true, casting: false, unavailable: false, rendered: false,
                                         freeze: UIImage(), outgoing: outgoing) == .firstFrame)
        #expect(PlayerStageFrame.resolve(isOwner: true, casting: false, unavailable: false, rendered: true,
                                         freeze: nil, outgoing: outgoing) == .none)
        #expect(PlayerStageFrame.resolve(isOwner: true, casting: false, unavailable: true, rendered: false,
                                         freeze: nil, outgoing: nil) == .none)
    }

    @Test func coverUsesPublishedViewportAndRoundsPortraitBudgetUp() {
        func layout(_ size: CGSize?, immersive: Bool = false) -> PlayerStageCover.Layout? {
            PlayerStageCover(url: "cover", viewport: size, portraitImmersive: immersive).layout(in: landscape)
        }
        let threshold = CGSize(width: 400, height: 420)
        #expect(layout(threshold) == .fit(threshold))
        #expect(layout(portrait) == .portrait(page: portrait, budget: CGSize(width: 416, height: 864)))
        #expect(layout(landscape, immersive: true) == .portrait(page: landscape, budget: CGSize(width: 416, height: 224)))
        #expect(layout(nil, immersive: true) == .fit(landscape))
        #expect(layout(CGSize(width: CGFloat.infinity, height: 50)) == .fit(landscape))
        #expect(PlayerStageCover(url: "", viewport: portrait, portraitImmersive: true).layout(in: landscape) == nil)
        #expect(PlayerStageCover(url: "cover", viewport: nil, portraitImmersive: false).layout(in: .zero) == nil)
    }

    @Test func stillFitsWithoutObscuringStageButRoutePlaceholderHasBlackBars() throws {
        let view = PlayerStageArtworkView(frame: CGRect(origin: .zero, size: landscape))
        let image = UIGraphicsImageRenderer(size: portrait).image { _ in }
        view.showStill(image, blackGround: false)
        let still = try #require(view.subviews.first as? UIImageView)
        #expect(still.image === image && still.contentMode == .scaleAspectFit)
        #expect(still.backgroundColor == .clear)
        #expect(view.clipsToBounds && view.accessibilityElementsHidden && !view.isUserInteractionEnabled)
        view.frame.size = portrait
        view.showStill(image, blackGround: true)
        #expect(view.subviews.count == 1 && still.frame == view.bounds)
        #expect(still.backgroundColor == .black)
        view.detach()
        #expect(still.image == nil && still.superview == nil)
    }

    @Test func coverCancelsBothLayoutsAndResumesOnlyTheLatestSource() throws {
        let window = UIWindow(frame: CGRect(origin: .zero, size: landscape))
        let host = PlayerStageArtworkView(frame: window.bounds)
        let view = host.firstFrame()
        func update(_ name: String, _ size: CGSize, immersive: Bool = false) {
            let cover = PlayerStageCover(url: "file:///\(name).jpg", viewport: size, portraitImmersive: immersive)
            view.configure(cover, scale: 2, reduceMotion: true, buffering: false, reports: false,
                           display: .centerOverlay, mode: .vod, speed: 0, accent: .orange)
            view.layoutIfNeeded()
        }
        update("one", landscape)
        #expect(view.request == nil)
        window.addSubview(host)
        view.setForeground(true)
        #expect(view.request?.displayMode == .entire && view.request?.scale == 2)
        let scrim = try #require(view.subviews.first { type(of: $0) == UIView.self })
        #expect(abs(scrim.alpha - 0.18) < 0.001)
        view.setForeground(false)
        #expect(view.request == nil)
        update("two", portrait)
        #expect(!view.subviews.contains { $0 is PortraitPagerCoverView })
        view.setForeground(true)
        let pager = try #require(view.subviews.compactMap { $0 as? PortraitPagerCoverView }.first)
        #expect(abs(scrim.alpha - 0.12) < 0.001 && pager.accessibilityElementsHidden)
        update("two", portrait, immersive: true)
        #expect(scrim.alpha == 0 && pager.superview === view)
        view.setForeground(false)
        #expect(pager.superview == nil)
        update("three", landscape)
        view.setForeground(true)
        #expect(view.request?.sourceURL == "file:///three.jpg")
        host.removeFromSuperview()
        #expect(view.request == nil)
        window.addSubview(host)
        #expect(view.request != nil)
        host.detach()
        window.addSubview(view)
        update("four", landscape)
        #expect(view.request == nil)
    }

    @Test func centerProgressKeepsSpeedAndSuppressionPreferences() throws {
        let view = PlayerStageArtworkCoverView(frame: CGRect(origin: .zero, size: landscape))
        let progress = try #require(view.subviews.compactMap { $0 as? PlayerBufferingView }.first)
        func update(_ display: PlayerLoadingDisplayMode, _ mode: PlayerMode) {
            view.configure(.init(url: nil, viewport: nil, portraitImmersive: false), scale: 2,
                           reduceMotion: true, buffering: true, reports: false, display: display,
                           mode: mode, speed: 2048, accent: .orange)
            view.layoutIfNeeded()
        }
        update(.centerOverlay, .vod)
        #expect(progress.center == CGPoint(x: 195, y: 110))
        #expect(progress.accessibilityLabel?.contains("2 KB/s") == true)
        update(.seekBarCapsule, .vod)
        #expect(progress.bounds.width == 44)
        update(.centerOverlay, .offline)
        #expect(progress.bounds.width == 44)
        view.detach()
        #expect(!progress.isPresented)
    }

    @Test func coverWaitsForRealBoundsAndRestoresLatestProgress() throws {
        let window = UIWindow(frame: CGRect(origin: .zero, size: landscape))
        let view = PlayerStageArtworkCoverView()
        window.addSubview(view)
        defer { view.detach() }
        let progress = try #require(view.subviews.compactMap { $0 as? PlayerBufferingView }.first)
        func update(_ speed: Double) {
            view.configure(.init(url: "file:///poster.jpg", viewport: landscape, portraitImmersive: false),
                           scale: 2, reduceMotion: true, buffering: true, reports: false,
                           display: .centerOverlay, mode: .vod, speed: speed, accent: .orange)
        }
        view.setForeground(true)
        update(1024)
        #expect(view.request == nil)
        view.frame = window.bounds
        view.layoutIfNeeded()
        #expect(view.request != nil)
        #expect(view.hitTest(progress.center, with: nil) == nil)
        view.setForeground(false)
        update(2048)
        #expect(view.request == nil && !progress.isPresented)
        view.setForeground(true)
        #expect(progress.accessibilityLabel?.contains("2 KB/s") == true)
        #expect(view.request != nil)
        view.frame.size = .zero
        view.layoutIfNeeded()
        #expect(view.request == nil)
    }

    @Test func ambientResizesFromZeroAndInvalidatesOldArtworkBeforeLayout() throws {
        let window = UIWindow(frame: CGRect(origin: .zero, size: landscape))
        let view = PlayerAmbientArtworkView()
        window.addSubview(view)
        defer { view.detach() }
        func update(_ name: String) {
            let source = PlayerAmbientSource(artwork: .init(url: "ambient://\(name)"), fallbackCover: nil)
            view.configure(source: source, style: .fullscreen(portrait: false), increasedContrast: false, reduceMotion: true)
        }
        update("old")
        let content = try #require(view.subviews.first)
        #expect(content.isHidden)
        view.frame = window.bounds
        view.layoutIfNeeded()
        let live = try #require(content.subviews.compactMap { $0 as? AmbientLiveLayerHostView }.first)
        let preview = try #require(content.subviews.compactMap { $0 as? UIImageView }.last)
        #expect(live.frame == view.bounds)
        #expect(view.hitTest(live.center, with: nil) == nil)
        preview.image = UIImage()
        update("new")
        #expect(preview.image == nil)
        update("old")
        view.layoutIfNeeded()
        preview.image = UIImage()
        view.frame.size = .zero
        view.layoutIfNeeded()
        #expect(content.isHidden && live.window == nil && preview.image == nil)
    }

    @Test func immersiveSourcesAndInlineHandoff() throws {
        let storyboard = PlayerAmbientSource(artwork: .init(url: "story"), fallbackCover: "poster")
        func source(_ mode: PlayerMode, portrait: Bool = false, cover: String? = nil) -> PlayerAmbientSource? {
            PlayerStageBackground.source(mode: mode, portrait: portrait, ambient: storyboard, cover: cover)
        }
        #expect(source(.vod) == storyboard)
        #expect(source(.offline) == nil)
        #expect(source(.offline, portrait: true, cover: "local")?.artwork.url == "local")
        #expect(source(.live)?.artwork.url == "ambient://live-frame")
        let window = UIWindow(frame: CGRect(origin: .zero, size: landscape))
        let view = PlayerStageArtworkView(frame: window.bounds)
        window.addSubview(view)
        func render(_ background: PlayerStageBackground, reduced: Bool = false) {
            view.showBackground(background, reduceTransparency: reduced, increasedContrast: false,
                                reduceMotion: true, animateGround: false)
        }
        let ambient = PlayerStageBackground.immersive(source: source(.live), portrait: false)
        render(ambient)
        let artwork = try #require(view.subviews.first as? PlayerAmbientArtworkView)
        let content = try #require(artwork.subviews.first)
        #expect(!content.isHidden)
        render(ambient, reduced: true)
        #expect(content.isHidden)
        render(ambient)
        render(.inline(unified: true))
        #expect(artwork.superview == nil && content.isHidden)
        #expect(view.backgroundColor?.cgColor.alpha == 0)
        render(.inline(unified: false))
        #expect(view.backgroundColor?.cgColor.alpha == 1)
        render(.clear)
        #expect(view.backgroundColor == .clear)
        render(.immersive(source: nil, portrait: false))
        #expect(view.backgroundColor == .black && view.subviews.isEmpty)
    }
}
