import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Offline player page")
struct OfflinePlayerPageTests {
    @Test(arguments: [false, true])
    func metadataInLightWindow(split: Bool) throws {
        let size = split ? CGSize(width: 1194, height: 834) : phone
        let page = OfflinePlayerPageController()
        let window = try mountOfflineTestPage(page, size: size)
        defer { page.tearDown(); window.isHidden = true }
        window.overrideUserInterfaceStyle = .light
        page.view.backgroundColor = PlayerAmbientPolicy.groundColor
        let stage = OfflinePlayerLayout(containerSize: size, isSplit: split, isPortraitContent: false,
            isCondensed: false, videoAspectRatio: 16.0 / 9, topSafeArea: 48, immersiveSize: nil)
        let data = OfflineMetadata(title: "从东京到镰仓，沿着海岸线坐一趟江之电", ownerName: "沿途放映室",
            qualityLabel: "1080P", fileSizeBytes: 530_000_000, onOpenOriginal: {}, canExport: true,
            onExport: {}, onSelectSleepTimer: { _ in }, onToggleDeleteAfterWatching: {})
        page.update(.playback(stage, data), reduceTransparency: false)
        page.view.layoutIfNeeded()
        let child = try #require(page.children.first as? OfflineMetadataController)
        child.view.layoutIfNeeded()
        let panel = try #require(child.view.superview)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: panel.frame, format: format).pngData {
            page.view.layer.render(in: $0.cgContext)
        }
        Attachment.record(image, named: "LightWindow-\(split).png")
        #expect(child.traitCollection.userInterfaceStyle == .dark)
        #expect(child.exportButton.traitCollection.userInterfaceStyle == .dark)
        if split { #expect(child.tableView.adjustedContentInset.top == 0) }
        #expect(panel.frame.minY >= stage.playerFrame.maxY || panel.frame.minX >= stage.playerFrame.maxX)
    }

    @Test func splitAvoidsDisplayDivisionAndAsymmetricInsets() throws {
        let bounds = CGRect(x: 0, y: 0, width: 950, height: 669)
        let safe = UIEdgeInsets(top: 48, left: 12, bottom: 20, right: 42)
        let gap = CGRect(x: 460, y: 0, width: 30, height: 669)
        for rtl in [false, true] {
            let split = try #require(OfflinePlayerLayout.Division(
                bounds: bounds, safeArea: safe, division: gap, regular: true, rtl: rtl))
            let layout = OfflinePlayerLayout(containerSize: bounds.size, isSplit: true, isPortraitContent: false,
                isCondensed: false, videoAspectRatio: nil, topSafeArea: 48, immersiveSize: nil, division: split)
            let panel = layout.metadataFrame(in: bounds, rightToLeft: rtl)
            #expect(panel.minX == (rtl ? 36 : 500))
            #expect(panel.maxX == (rtl ? 450 : 884))
            #expect(panel.minY == 72 && panel.maxY == 625)
            #expect(layout.playerFrame.maxX <= 450)
        }
        #expect(OfflinePlayerLayout.Division(bounds: bounds, safeArea: safe, division: gap, regular: false, rtl: false) == nil)
    }

    @Test func offlinePortraitRestoresFullWidthAndMetadataAfterHover() throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 852)
        let safe = UIEdgeInsets(top: 72, left: 12, bottom: 34, right: 20)
        let canvas = VideoDetailLayoutMetrics.Canvas(safeArea: safe)
        let fold = CGRect(x: 0, y: 416, width: 600, height: 20)
        let hover = try #require(VideoDetailLayoutMetrics.HoverSplit(bounds: bounds, safeArea: safe, division: fold))
        for split in [nil, hover, nil] {
            let layout = OfflinePlayerLayout(containerSize: bounds.size, isSplit: false, isPortraitContent: false,
                isCondensed: false, videoAspectRatio: nil, topSafeArea: safe.top, immersiveSize: nil,
                hoverSplit: split, canvas: canvas)
            let panel = layout.metadataFrame(in: bounds, rightToLeft: false)
            #expect(!layout.isImmersive)
            if split == nil {
                #expect(layout.playerFrame.minX == 0)
                #expect(layout.playerFrame.width == bounds.width)
                #expect(panel.width == bounds.width)
                #expect(panel.minY == layout.playerFrame.maxY)
                #expect(panel.maxY == bounds.maxY)
            } else {
                #expect(layout.playerFrame.maxY == fold.minY)
                #expect(panel.minY == fold.maxY)
            }
        }
    }

    @Test func offlineMetadataStartsBelowHorizontalDivision() throws {
        let bounds = CGRect(x: 0, y: 0, width: 669, height: 950)
        let safe = UIEdgeInsets(top: 46, left: 0, bottom: 20, right: 0)
        let fold = CGRect(x: 0, y: 464, width: 669, height: 22)
        let hover = try #require(VideoDetailLayoutMetrics.HoverSplit(bounds: bounds, safeArea: safe, division: fold))
        let layout = OfflinePlayerLayout(containerSize: bounds.size, isSplit: false, isPortraitContent: false,
            isCondensed: false, videoAspectRatio: nil, topSafeArea: safe.top, immersiveSize: nil, hoverSplit: hover)
        #expect(layout.playerFrame.maxY == fold.minY)
        #expect(layout.metadataFrame(in: bounds, rightToLeft: false).minY == fold.maxY)
    }

    @Test func flatSplitTracksSideControlsAtConstantWindowSize() {
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        for rtl in [true, false] {
            for left: CGFloat in [0, 96] {
                let safe = UIEdgeInsets(top: 32, left: left, bottom: 18, right: 96 - left)
                let canvas = VideoDetailLayoutMetrics.Canvas(safeArea: safe, rtl: rtl)
                let layout = OfflinePlayerLayout(containerSize: bounds.size, isSplit: true, isPortraitContent: false,
                    isCondensed: false, videoAspectRatio: nil, topSafeArea: canvas.top, immersiveSize: nil, canvas: canvas)
                let panel = layout.metadataFrame(in: bounds, rightToLeft: rtl)
                #expect(panel.minY == 56 && panel.maxY == 627)
                #expect(layout.playerFrame.minX == canvas.leading + DetailStageLayout.outerMargin)
                #expect(layout.playerFrame.minY == panel.minY)
                #expect((rtl ? panel.minX : bounds.maxX - panel.maxX) == canvas.trailing + DetailStageLayout.outerMargin)
            }
        }
    }

    private let phone = CGSize(width: 390, height: 844)
    private let wide = CGSize(width: 1200, height: 360)

    private func layout(_ size: CGSize, immersive: Bool = false) -> OfflinePlayerLayout {
        OfflinePlayerLayout(containerSize: size, layoutContainerSize: .zero,
                            isRegularWidth: true, supportsPadSplit: true,
                            isPortraitContent: true, isCondensed: false,
                            topSafeArea: 47, immersiveSize: immersive ? size : nil)
    }

    @Test("Inline navigation passes touches through outside buttons and mirrors the row")
    func inlineNavigation() throws {
        let overlay = OfflineNavigationView(frame: CGRect(origin: .zero, size: phone))
        overlay.semanticContentAttribute = .forceRightToLeft
        var taps = 0
        let actions = PlayerPageNavigationActions(onBack: { taps += 1 }, onHome: {},
                                                 onDownload: nil, onReport: nil)
        overlay.update(hasExitChrome: true, controlsVisible: false, cornerRadius: 12, actions: actions)
        #expect(overlay.accessibilityElementsHidden && !overlay.isUserInteractionEnabled)
        overlay.update(hasExitChrome: true, controlsVisible: true, cornerRadius: 12, actions: actions)
        overlay.layoutIfNeeded()
        #expect(overlay.row.frame.maxX == phone.width - PlayerPageNavigationButtons.inlineHorizontalPadding)
        #expect(overlay.hitTest(CGPoint(x: 150, y: 30), with: nil) == nil)
        let back = try #require(overlay.row.subviews.first { $0.accessibilityIdentifier == "player.pageBack" } as? UIButton)
        let point = back.convert(CGPoint(x: back.bounds.midX, y: back.bounds.midY), to: overlay)
        #expect(overlay.hitTest(point, with: nil) === back)
        back.sendActions(for: .touchUpInside)
        #expect(taps == 1)
        overlay.update(hasExitChrome: false, controlsVisible: false, cornerRadius: 0, actions: actions)
        #expect(!overlay.accessibilityElementsHidden && overlay.isUserInteractionEnabled)
    }

    @Test("The phone panel follows the safe inset and inline slot even behind an immersive player")
    func phoneFrames() {
        let bounds = CGRect(origin: .zero, size: phone)
        let inline = layout(phone)
        let panel = inline.metadataFrame(in: bounds, rightToLeft: false)
        #expect(inline.playerFrame.minY == 47)
        #expect(panel.minY == inline.playerFrame.maxY)
        #expect(panel.height == DetailPlayerGeometry.minPeekHeight)
        #expect(panel.maxY == bounds.maxY)
        let full = layout(phone, immersive: true)
        #expect(full.playerFrame == bounds)
        #expect(full.metadataFrame(in: bounds, rightToLeft: false) == panel)
        #expect(full.metadataFrame(in: CGRect(x: 0, y: 0, width: 390, height: 250), rightToLeft: false).height == 0)
    }

    @Test("A height-limited split centers the player in its own column and mirrors the companion")
    func splitFrames() {
        let split = layout(wide, immersive: true)
        let bounds = CGRect(origin: .zero, size: wide)
        let panel = split.metadataFrame(in: bounds, rightToLeft: false)
        let margin = DetailStageLayout.outerMargin
        #expect(split.isSplit && !split.isImmersive)
        #expect(split.playerFrame.midX == margin + split.primaryColumnWidth / 2)
        #expect(split.playerFrame.minY == margin && split.playerFrame.maxY <= wide.height - margin)
        #expect(panel.minX == margin + split.primaryColumnWidth + DetailStageLayout.columnGap)
        #expect(panel.maxX == wide.width - margin && panel.height == wide.height - 2 * margin)
        #expect(split.metadataFrame(in: bounds, rightToLeft: true).minX == margin)
    }

    @Test("Collapse applies only to the current download; departure freezes appearance, not availability")
    func stageTransitions() {
        var state = OfflinePlayerPageState(isImmersive: true)
        state.routeChanged(wasActive: true, isActive: false, isSplit: false)
        state.collapse(downloadID: "a")
        #expect(state.stage(hasItem: true, isSplit: false, isActive: false) == .immersive)
        #expect(state.stage(hasItem: true, isSplit: true, isActive: false) == .inline)
        state.routeChanged(wasActive: false, isActive: true, isSplit: false)
        #expect(state.stage(hasItem: true, isSplit: false, isActive: true) == .inline)
        func promotes(_ id: String) -> Bool {
            state.shouldPromote(downloadID: id, mode: .immersiveFullscreen, isSplit: false,
                                compactFraming: true, aspectRatio: 0.6, portraitFallback: false)
        }
        #expect(!promotes("a") && promotes("b"))
        state.resetCollapse()
        #expect(promotes("a"))
        state.enterImmersive()
        state.assetValid = false
        #expect(state.stage(hasItem: true, isSplit: false, isActive: true) == .unavailable(.invalidFiles))
        #expect(state.stage(hasItem: false, isSplit: false, isActive: true) == .unavailable(.missing))
    }

    @Test("Editing and table identity survive immersive and split changes, then detach on teardown")
    func reuseMetadata() throws {
        let items = ["a", "b"].map { id in
            PlaybackQueueItem(id: id, aid: 1, cid: 2, title: id, artist: "UP",
                              originRoute: .offlinePlayer(id), originScreenRoute: .offline(.single(id)))
        }
        let queue = PlaybackQueueContext(kind: .offline(name: "Offline"), items: items)
        let data = OfflineMetadata(title: "Clip", ownerName: "UP", qualityLabel: "", fileSizeBytes: 0,
                                   playlistQueue: queue, currentQueue: { queue })
        let page = OfflinePlayerPageController()
        let window = try mountOfflineTestPage(page, size: phone)
        defer { window.isHidden = true }
        page.update(.playback(layout(phone), data), reduceTransparency: false)
        let child = try #require(page.children.first as? OfflineMetadataController)
        #expect(child.tableView.window === window)
        let panel = try #require(child.view.superview)
        child.setEditing(true, animated: false)
        page.update(.playback(layout(phone, immersive: true), data), reduceTransparency: false)
        #expect(panel.alpha == 0 && !panel.isUserInteractionEnabled && panel.accessibilityElementsHidden)
        page.view.frame.size = wide
        page.update(.playback(layout(wide), data), reduceTransparency: true)
        page.view.layoutIfNeeded()
        #expect(page.children.count == 1 && page.children.first === child && child.isEditing)
        #expect(panel.alpha == 1 && panel.isUserInteractionEnabled && !panel.accessibilityElementsHidden)
        #expect(panel.layer.cornerRadius == DetailStageLayout.panelCornerRadius)
        #expect(child.view.frame == panel.bounds && panel.frame.width == layout(wide).metadataWidth)
        page.tearDown()
        #expect(child.parent == nil && child.tableView.dataSource == nil)
    }

    @Test("Unavailable pages distinguish deleted records from invalid files and retire old navigation")
    func unavailable() throws {
        let page = OfflinePlayerPageController()
        page.view.frame = CGRect(origin: .zero, size: phone)
        var taps: [String] = []
        let actions = PlayerPageNavigationActions(onBack: { taps.append("back") }, onHome: { taps.append("home") },
                                                 onDownload: nil, onReport: nil)
        let data = OfflineMetadata(title: "Clip", ownerName: "", qualityLabel: "", fileSizeBytes: 0)
        page.update(.playback(layout(phone), data), reduceTransparency: false)
        let old = try #require(page.children.first as? OfflineMetadataController)
        page.update(.unavailable(.missing, actions), reduceTransparency: false)
        #expect(old.parent == nil && old.tableView.dataSource == nil && old.tableView.delegate == nil)
        let empty = try #require(page.view.subviews.compactMap { $0 as? UIContentUnavailableView }.first)
        let config: any UIContentConfiguration = empty.configuration
        #expect((config as? UIContentUnavailableConfiguration)?.text == String(localized: "Not Available"))
        page.update(.unavailable(.invalidFiles, actions), reduceTransparency: false)
        page.view.layoutIfNeeded()
        let updated: any UIContentConfiguration = empty.configuration
        let invalid = try #require(updated as? UIContentUnavailableConfiguration)
        #expect(invalid.text == String(localized: "Download unavailable"))
        let back = try #require(invalid.buttonProperties.primaryAction)
        let row = try #require(page.view.subviews.compactMap { $0 as? PlayerChromeButtonRow }.first)
        let home = try #require(row.subviews.first { $0.accessibilityIdentifier == "player.pageHome" } as? UIButton)
        UIButton().sendAction(back)
        home.sendActions(for: .touchUpInside)
        page.update(.playback(layout(phone), data), reduceTransparency: false)
        UIButton().sendAction(back)
        home.sendActions(for: .touchUpInside)
        #expect(taps == ["back", "home"])
        #expect(empty.isHidden && row.isHidden && page.children.count == 1 && page.children.first !== old)
        page.tearDown()
    }

    @Test("Offline playback route enforces dark cinematic styling and keeps unavailable chrome below safe area")
    func darkStageAndUnavailableSafeArea() throws {
        let coordinator = AppCoordinator(playbackHookProvider: { nil })
        let route = Route.offlinePlayer("missing")
        coordinator.navigate(to: route)
        let session = OfflinePlayerSession(
            pagingContext: .single("missing"),
            routePosition: coordinator.playerRoutePosition(for: route),
            coordinator: coordinator,
            downloads: [],
            regularWidth: false
        )
        let controller = OfflinePlayerSessionController(session: session)
        let window = try mountOfflineTestPage(controller, size: phone)
        window.overrideUserInterfaceStyle = .light
        defer { controller.tearDown(); window.isHidden = true }
        controller.view.layoutIfNeeded()
        #expect(controller.overrideUserInterfaceStyle == .dark)
        #expect(controller.traitCollection.userInterfaceStyle == .dark)
        #expect(controller.page.overrideUserInterfaceStyle == .dark)

        let page = OfflinePlayerPageController()
        let pageWindow = try mountOfflineTestPage(page, size: phone)
        defer { page.tearDown(); pageWindow.isHidden = true }
        page.additionalSafeAreaInsets = UIEdgeInsets(top: 24, left: 0, bottom: 0, right: 0)
        let actions = PlayerPageNavigationActions(onBack: {}, onHome: {}, onDownload: nil, onReport: nil)
        page.update(.unavailable(.missing, actions), reduceTransparency: false)
        page.view.layoutIfNeeded()
        let row = try #require(page.view.subviews.compactMap { $0 as? PlayerChromeButtonRow }.first)
        #expect(row.frame.minY == page.view.safeAreaInsets.top + PlayerPageNavigationButtons.topPadding)
        #expect(page.view.safeAreaInsets.top >= 24)
    }
}
