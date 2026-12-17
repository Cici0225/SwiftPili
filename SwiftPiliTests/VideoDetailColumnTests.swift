import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct VideoDetailColumnTests {
    @Test func embeddedCommentPanelConsumesHorizontalSafeAreaOnce() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        let navigation = CommentReplyNavigationController()
        host.addChild(navigation)
        host.view.addSubview(navigation.view)
        navigation.didMove(toParent: host)
        let page = CommentFeedPageController()
        navigation.usesPanelWidth = true
        defer { page.tearDown(); window.isHidden = true }
        let header = CommentSheetListHeader(total: 1, sortSelection: .latest,
                                            anchors: CommentZoomAnchors(), onSelectSort: { _ in }, onClose: {})
        let item = UIKitCommentFeedItem(id: 1, fingerprint: 1, nativeView: { UILabel() })
        page.apply(config: .init(items: [item]), environment: .init(), header: .sheet(header),
                   locating: false, bottomInset: 0)
        navigation.setViewControllers([page], animated: false)
        window.isHidden = false
        window.layoutIfNeeded()
        let safe = host.view.safeAreaLayoutGuide.layoutFrame
        let width = min(safe.width, 337)
        let list = page.feed.collectionView
        for x in [safe.minX, safe.maxX - width] {
            navigation.view.frame = CGRect(x: x, y: safe.minY, width: width, height: safe.height)
            navigation.view.layoutIfNeeded()
            page.view.layoutIfNeeded()
            list.layoutIfNeeded()
            #expect(page.header?.frame.width == width)
            #expect(list.safeAreaInsets.left == 0)
            #expect(list.safeAreaInsets.right == 0)
            let cell = try #require(list.layoutAttributesForItem(at: IndexPath(item: 0, section: 0)))
            #expect(abs(cell.frame.width - page.feed.measuredColumnWidth(for: width, safeAreaInsets: .zero)) < 0.5)
        }
    }

    @Test func foldingAnIdleCommentColumnKeepsTheDrawerClosed() {
        let route = VideoRouteLifecycle(viewModel: VideoDetailViewModel())
        route.prepareCommentTransfer(toWide: true, stageVisible: true)
        route.prepareCommentTransfer(toWide: false, stageVisible: false)
        #expect(!route.commentPresentation.isPresented)
    }

    @Test func movingCommentsBetweenHostsKeepsSessionAndReadingPosition() throws {
        let model = VideoDetailViewModel()
        let lineage = UUID()
        model.commentListReceipt = .init(source: .init(videoID: .aid(1), aid: 1, generation: 1),
                                         sort: .top, lineage: lineage)
        let route = VideoRouteLifecycle(viewModel: model)
        let session = route.playbackSession
        let target = route.viewportTarget
        route.prepareCommentTransfer(toWide: true, stageVisible: true)
        let feed = UIKitCommentFeedViewController()
        feed.view.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        feed.view.layoutIfNeeded()
        let items = (1...50).map { id in
            UIKitCommentFeedItem(id: id, fingerprint: id, nativeView: {
                let label = UILabel()
                label.text = "Comment \(id)"
                return label
            })
        }
        feed.apply(config: .init(items: items), environment: .init(), externalBottomSafeAreaInset: 0)
        let list = feed.collectionView
        list.layoutIfNeeded()
        list.contentOffset.y = 480
        list.layoutIfNeeded()
        let first = try #require(list.indexPathsForVisibleItems.min())
        let expected = try #require(feed.dataSource?.itemIdentifier(for: first))
        route.commentReadingPosition.bind(feed, lineage: lineage, wide: true)
        // The active fold forced Stage, while the user's saved presentation is Hero.
        route.prepareCommentTransfer(toWide: false, stageVisible: false)
        #expect(route.commentPresentation.isPresented)
        let anchor = try #require(route.commentReadingPosition.restoredID(lineage: lineage))
        #expect(expected == .item(anchor))
        #expect(route.commentReadingPosition.restoredID(lineage: UUID()) == nil)
        #expect(route.playbackSession === session)
        #expect(route.viewportTarget === target)
    }

    @Test func dividedDetailPreservesHeroAndStageTransitions() throws {
        let bounds = CGRect(x: 0, y: 0, width: 950, height: 669)
        let safe = UIEdgeInsets(top: 48, left: 12, bottom: 20, right: 42)
        for rtl in [false, true] {
            let controller = DetailStageController(initialPresentation: .hero)
            let folded = try #require(VideoDetailLayoutMetrics.DividedViewport(
                bounds: bounds, safeArea: safe, division: CGRect(x: 460, y: 0, width: 30, height: 669),
                regularWidth: true, rtl: rtl
            ))
            #expect(folded.geometry.playerOriginX + folded.geometry.playerSize.width <= 450)
            #expect(folded.geometry.columnOriginX + folded.geometry.columnWidth == 450)
            #expect(VideoDetailLayoutMetrics.DividedViewport(
                bounds: bounds, safeArea: safe, division: nil, regularWidth: true, rtl: rtl
            ) == nil)
            let canvas = VideoDetailLayoutMetrics.Canvas(safeArea: safe, rtl: rtl)
            let hero = canvas.geometry(for: controller, width: bounds.width, height: bounds.height)
            #expect(hero.columnOriginX == (rtl ? 42 : 12))
            #expect(hero.columnWidth == bounds.inset(by: safe).width)
            controller.heroBarHeight = 180
            let measured = canvas.geometry(for: controller, width: bounds.width, height: bounds.height)
            #expect(measured.playerSize.height < hero.playerSize.height)
            controller.handleScroll(offset: 60, isWideLayout: true, motion: .current)
            let stage = canvas.geometry(for: controller, width: bounds.width, height: bounds.height)
            #expect(stage.columnWidth > folded.geometry.columnWidth)
            #expect(stage.panelWidth == DetailStageLayout.panelMinimumWidth)
        }
    }

    @Test func expandedSingleVideoKeepsControlsWhileMovingThroughHover() throws {
        let route = VideoRouteLifecycle(viewModel: VideoDetailViewModel())
        let detail = VideoDetailView(motion: .current, target: .init(videoID: .aid(1)), lifecycle: route,
                                     routePosition: nil, coordinator: AppCoordinator(), environment: .init())
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 852)
        let safe = UIEdgeInsets(top: 72, left: 0, bottom: 30, right: 0)
        let fold = CGRect(x: 0, y: 416, width: 600, height: 20)
        route.containerMetrics = .init(initialBounds: bounds)
        route.canvas = .init(safeArea: safe)
        route.stageController.transition(to: .hero, isWideLayout: true, motion: .current)
        let session = route.playbackSession
        let saved = route.stageController.presentation
        for region: CGRect? in [nil, fold, nil] {
            route.hoverSplit = .init(bounds: bounds, safeArea: safe, division: region)
            route.prepareCommentTransfer(toWide: detail.isWideLayout, stageVisible: detail.stagePresentation == .stage)
            if let region {
                route.commentPresentation.isPresented = true
                #expect(!detail.isWideLayout)
                #expect(detail.compactCommentsOverlayConfiguration.topInset + safe.top == region.maxY)
            } else {
                #expect(!detail.isWideLayout)
                #expect(detail.stagePresentation == saved)
                #expect(detail.containerWidth == bounds.width)
            }
            #expect(route.playbackSession === session)
            #expect(route.stageController.presentation == saved)
        }
    }

    @Test func horizontalPlayerUsesLocalSafeArea() throws {
        let bounds = CGRect(x: 12, y: 50, width: 660, height: 950)
        let safe = UIEdgeInsets(top: 30, left: 12, bottom: 20, right: 42)
        let gap = CGRect(x: 12, y: 500, width: 660, height: 24)
        let hover = try #require(VideoDetailLayoutMetrics.HoverSplit(bounds: bounds, safeArea: safe, division: gap))
        let canvas = VideoDetailLayoutMetrics.Canvas(safeArea: safe)
        #expect(bounds.minY + canvas.top + hover.playerHeight == gap.minY)
        #expect(bounds.minY + canvas.top + hover.contentStartOffset == gap.maxY)
        #expect(hover.playerHeight == 420)
        #expect(hover.contentStartOffset == 444)
        #expect(VideoDetailLayoutMetrics.HoverSplit(bounds: bounds, safeArea: safe, division: nil) == nil)
        #expect(VideoDetailLayoutMetrics.HoverSplit(bounds: bounds, safeArea: safe,
                                                     division: gap.offsetBy(dx: 0, dy: 300)) == nil)
    }

    @Test func narrowPaneKeepsVideoAndMetadataOnTheLargerSide() throws {
        let bounds = CGRect(x: 0, y: 0, width: 760, height: 640)
        let safe = UIEdgeInsets(top: 22, left: 20, bottom: 18, right: 40)
        for regular in [true, false] {
            for rtl in [true, false] {
                for x: CGFloat in [160, 530] {
                    let fold = CGRect(x: x, y: 0, width: 20, height: 640)
                    let pane = try #require(VideoDetailLayoutMetrics.singlePane(
                        bounds: bounds, safeArea: safe, division: fold, regular: regular, rtl: rtl))
                    #expect(pane.maxX <= fold.minX || pane.minX >= fold.maxX)
                    #expect(pane.minX == (x == 160 ? 180 : 20))
                    #expect(pane.maxX == (x == 160 ? 720 : 530))
                    let canvas = VideoDetailLayoutMetrics.Canvas(safeArea: safe, rtl: rtl, singlePane: pane)
                    let offline = OfflinePlayerLayout(containerSize: bounds.size, isSplit: false,
                        isPortraitContent: false, isCondensed: false, videoAspectRatio: nil,
                        topSafeArea: safe.top, immersiveSize: bounds.size, canvas: canvas)
                    #expect(!offline.isImmersive && pane.contains(offline.playerFrame))
                    #expect(pane.contains(offline.metadataFrame(in: bounds, rightToLeft: rtl)))
                }
            }
        }
        #expect(VideoDetailLayoutMetrics.singlePane(bounds: bounds, safeArea: safe,
            division: nil, regular: true, rtl: false) == nil)
    }

    @Test func activeFoldAccommodatesSideControlsWithoutShrinkingFlatPanels() throws {
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        let gap = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        let controller = DetailStageController(initialPresentation: .stage)
        for rtl in [false, true] {
            let safe = UIEdgeInsets(top: 24, left: rtl ? 96 : 0, bottom: 20, right: rtl ? 0 : 96)
            let split = try #require(VideoDetailLayoutMetrics.dividedStage(
                bounds: bounds, safeArea: safe, division: gap, regularWidth: true, rtl: rtl
            ))
            #expect(split.panelWidth == 325)
            #expect(split.columnOriginX + split.columnWidth < gap.minX)
            let flat = VideoDetailLayoutMetrics.Canvas(safeArea: safe, rtl: rtl)
                .geometry(for: controller, width: bounds.width, height: bounds.height)
            #expect(flat.panelWidth == DetailStageLayout.panelMinimumWidth)
        }
    }

    @Test func dividedStageRespectsAsymmetricSafeAreaAndReadingDirection() throws {
        let bounds = CGRect(x: 0, y: 0, width: 950, height: 669)
        let safe = UIEdgeInsets(top: 48, left: 12, bottom: 20, right: 42)
        let division = CGRect(x: 460, y: 0, width: 30, height: 669)
        for rtl in [false, true] {
            let stage = try #require(VideoDetailLayoutMetrics.dividedStage(
                bounds: bounds, safeArea: safe, division: division, regularWidth: true, rtl: rtl
            ))
            #expect(stage.columnOriginX == (rtl ? 66 : 36))
            #expect(stage.columnOriginX + stage.columnWidth == 450)
            #expect(stage.playerOriginX + stage.playerSize.width <= 450)
            #expect(stage.panelWidth == (rtl ? 414 : 384))
        }
        #expect(VideoDetailLayoutMetrics.dividedStage(
            bounds: bounds, safeArea: safe, division: division, regularWidth: false, rtl: false
        ) == nil)
        #expect(VideoDetailLayoutMetrics.dividedStage(
            bounds: bounds, safeArea: safe, division: nil, regularWidth: true, rtl: false
        ) == nil)
        #expect(VideoDetailLayoutMetrics.dividedStage(
            bounds: CGRect(x: 0, y: 0, width: 720, height: 640), safeArea: safe,
            division: division, regularWidth: true, rtl: false
        ) == nil)
    }

    @Test func immersiveStageClipsNeighboursWithoutMovingViewport() throws {
        let stage = VideoDetailStageController()
        let root = try #require(stage.view)
        let frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        root.frame = frame
        stage.updateNeighbours([.init(offset: 844, size: frame.size, budget: frame.size, url: "",
                                      metadata: .init(title: "", owner: "", avatar: "", showsDock: true))], scale: 2)
        let cover = try #require(root.subviews.compactMap { $0 as? PortraitPagerCoverView }.first)
        stage.positionPages(offset: -100, immersive: true)
        root.layoutIfNeeded()
        #expect(root.frame == frame && root.clipsToBounds)
        #expect(cover.frame.minY - root.bounds.minY == 744)
        stage.positionPages(offset: 0, immersive: false)
        #expect(!root.clipsToBounds && root.bounds.origin == .zero)
        stage.detach()
        #expect(cover.superview == nil)
    }

    @Test func hostedStageRoutesOnlyNavigationButtonsAndDetaches() throws {
        let stage = VideoDetailStageController()
        let target = PlayerViewportTarget()
        let input = PlayerDetailInlineNavigationOverlay(
            player: .shared, isActiveRoute: true, hasInlineExitChrome: { false },
            actions: .init(onBack: {}, onHome: {}, onDownload: nil, onReport: nil)
        )
        let root = try #require(stage.view)
        root.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        root.semanticContentAttribute = .forceLeftToRight
        stage.update(target: target, mode: .hosted, navigation: input, radius: 0, duration: 0)
        root.layoutIfNeeded()
        let navigation = try #require(root.subviews.last as? PlayerDetailNavigationView)
        #expect(navigation.frame.origin == .zero)
        #expect(navigation.bounds.height == navigation.measuredSize(proposedWidth: 320).height)
        let button = CGPoint(x: 34, y: 30)
        #expect(root.hitTest(button, with: nil) != nil)
        #expect(root.hitTest(CGPoint(x: 160, y: 30), with: nil) == nil)
        #expect(root.hitTest(CGPoint(x: 160, y: 140), with: nil) == nil)

        stage.update(target: target, mode: .hosted, navigation: nil, radius: 0, duration: 0)
        #expect(navigation.isHidden && navigation.accessibilityElementsHidden)
        #expect(root.hitTest(button, with: nil) == nil)
        stage.update(target: target, mode: .hosted, navigation: input, radius: 0, duration: 0)
        #expect(root.subviews.last === navigation)
        #expect(!navigation.isHidden)
        stage.detach()
        #expect(navigation.isHidden && navigation.accessibilityElementsHidden)
    }

    @Test func surfaceFadesOnlyForActivationOrStillPresence() {
        typealias Mode = VideoDetailSurfaceView.Mode
        let cover = Mode.cover("first")
        let still = Mode.still(UIImage())
        #expect(!cover.fades(to: .cover("refreshed")))
        #expect(!Mode.cover(nil).fades(to: cover))
        #expect(!still.fades(to: .still(UIImage())))
        #expect(!Mode.hosted.fades(to: .live))
        #expect(cover.fades(to: still))
        #expect(still.fades(to: cover))
        #expect(Mode.live.fades(to: cover))
        #expect(still.fades(to: .hosted))
    }

    @Test func compactViewportAcceptsRotationBeforeWindowCatchesUp() {
        let portrait = CGSize(width: 320, height: 568)
        let landscape = CGSize(width: 568, height: 320)
        #expect(VideoDetailViewportView.acceptedSize(landscape, window: portrait) == landscape)
        #expect(VideoDetailViewportView.acceptedSize(portrait, window: landscape) == portrait)
        #expect(VideoDetailViewportView.acceptedSize(portrait, window: portrait) == portrait)
        #expect(VideoDetailViewportView.acceptedSize(CGSize(width: 320, height: 320), window: portrait) == nil)
        #expect(VideoDetailViewportView.acceptedSize(.zero, window: landscape) == nil)
    }

    @Test func playlistIgnoresCompactCommentChangesAfterWideRebind() async {
        let comments = CommentZoomPresentation()
        let view = VideoDetailPlaylistView(frame: .zero)
        var delivered: [Bool] = []
        view.observeComments(comments, isPlaying: { false }) { _, value, _ in delivered.append(value) }
        comments.isPresented = true
        view.observeComments(nil, isPlaying: { false }) { _, value, _ in delivered.append(value) }
        await Task.yield()
        #expect(delivered == [false, false])
        view.observeComments(comments, isPlaying: { false }) { _, value, _ in delivered.append(value) }
        #expect(delivered.last == true)
        comments.isPresented = false
        view.reset()
        await Task.yield()
        #expect(delivered == [false, false, true])
    }

    @Test func inlineSurfaceReleasesStillAndDoesNotInterceptPlayback() throws {
        let surface = VideoDetailSurfaceView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let artwork = try #require(surface.subviews.first)
        surface.apply(.still(UIImage()), radius: 12, duration: 0)
        #expect(artwork.alpha == 1)
        #expect(surface.layer.cornerRadius == 12)
        surface.apply(.live, radius: 0, duration: 0)
        #expect(artwork.alpha == 0)
        #expect(!surface.isUserInteractionEnabled)
        surface.apply(.hosted, radius: 0, duration: 0)
        #expect(artwork.alpha == 1)
        surface.reset()
        #expect(surface.mode == nil)
        #expect(artwork.alpha == 0)
    }

    @Test func viewportCoalescesLayoutAndCancelsDetachedDelivery() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let viewport = VideoDetailViewportView(frame: window.bounds)
        var sizes: [CGSize] = []
        viewport.report = { sizes.append($0) }
        window.addSubview(viewport)
        viewport.layoutIfNeeded()
        viewport.frame.size.height = 800
        viewport.setNeedsLayout()
        viewport.layoutIfNeeded()
        for _ in 0..<20 where sizes.isEmpty { await Task.yield() }
        #expect(sizes == [viewport.bounds.size])
        viewport.setNeedsLayout()
        viewport.layoutIfNeeded()
        await Task.yield()
        viewport.frame.size.height = 760
        viewport.setNeedsLayout()
        viewport.layoutIfNeeded()
        viewport.removeFromSuperview()
        await Task.yield()
        #expect(sizes.count == 1)
    }

    @Test func commentNavigationSurvivesConsumptionButCancelsOnDeparture() async {
        let controller = VideoDetailErrorController()
        var delivered: [Int] = []
        controller.updateNavigation(sequence: 1, active: true) { delivered.append(1) }
        controller.updateNavigation(sequence: 1, active: true) { delivered.append(2) }
        controller.updateNavigation(sequence: nil, active: true) { delivered.append(3) }
        await controller.navigationTask?.value
        #expect(delivered == [1])

        controller.updateNavigation(sequence: 2, active: true) { delivered.append(4) }
        let queued = controller.navigationTask
        controller.detachPage()
        await queued?.value
        #expect(queued?.isCancelled == true)
        #expect(delivered == [1])
    }

    @Test func playbackSyncTracksExitResumeAndMediaChanges() {
        typealias State = VideoDetailErrorController.PlaybackState
        let initial = State()
        let fullscreen = State(fullscreen: true)
        #expect(!fullscreen.needsLiveSync(from: initial))
        #expect(initial.needsLiveSync(from: fullscreen))
        #expect(State(sceneActive: true).needsLiveSync(from: initial))
        #expect(State(aid: 7).needsLiveSync(from: initial))
        #expect(State(cid: 8).needsLiveSync(from: initial))
        #expect(!State(rendered: true, related: ["BV1"]).needsLiveSync(from: initial))
    }

    @Test func routeActivationDeduplicatesAndCancelsOnDeparture() async {
        let controller = VideoDetailErrorController()
        var edges: [Bool] = []
        var activations = 0
        func update(_ active: Bool) {
            controller.updateRoute(active: active, changed: { _, next in edges.append(next) },
                                   activate: { activations += 1 }, settle: {
                                       try? await Task.sleep(for: .seconds(30))
                                   })
        }
        update(true)
        update(true)
        await controller.activationTask?.value
        let transition = controller.transitionTask
        update(false)
        await transition?.value
        await controller.activationTask?.value
        #expect(edges == [true, false])
        #expect(activations == 1)
        #expect(transition?.isCancelled == true)
        #expect(controller.transitionTask == nil)

        update(true)
        let queued = controller.activationTask
        controller.detachPage()
        await queued?.value
        #expect(queued?.isCancelled == true)
        #expect(activations == 1)
        #expect(edges == [true, false])
    }

    @Test func detailErrorRetiresOnSourceChangeWithoutReplayingOldToast() {
        let controller = VideoDetailErrorController()
        let model = VideoDetailViewModel()
        var source = 1
        func update() {
            controller.update(model: model, toast: model.toast, active: true,
                              isCurrent: { [expected = source] in source == expected })
        }
        model.toast = ToastMessage(text: "Failure", style: .error)
        update()
        let first = controller.pending
        #expect(first != nil)
        source = 2
        update()
        #expect(first?.isCancelled == true)
        #expect(controller.pending == nil)
        model.toast = ToastMessage(text: "New", style: .success)
        update()
        #expect(controller.pending == nil)
        #expect(model.toast?.text == "New")
    }

    private func creator(_ presentation: DetailStagePresentation?, comments: Int? = 20, width: CGFloat = 768) -> UIKitVideoCreatorActionsCell.Model {
        let title = UIKitVideoTitleStatsCell.Model(title: "A long video title", canExpand: true, isExpanded: false,
            playsText: "100", danmakuText: "50", onlineText: nil, timeAgoText: "Today", aiSummarySectionCount: nil,
            horizontalInset: 24, showsTitle: false)
        return .init(videoKey: "video", ownerMid: 10, ownerName: "Example", ownerAvatarURL: "", isFollowing: false,
                     isFollowMutating: false, likeCount: 12345, coinCount: 3, favoriteCount: 89, shareCount: 0,
                     isLiked: true, isCoined: false, isFavorited: false, hasShared: false, isInWatchLater: false,
                     compactActions: presentation == nil, horizontalInset: presentation == .stage ? 4 : 16,
                     presentation: presentation, singleRow: presentation != nil && UIKitVideoCreatorActionsCell.fitsSingleRow(
                        width: width, inset: presentation == .stage ? 4 : 16, hero: presentation == .hero),
                     heroTitle: presentation == .hero ? title : nil,
                     commentCount: presentation == .hero ? comments : nil)
    }

    private func button(_ id: String, in view: UIView) -> UIButton? {
        if view.accessibilityIdentifier == id { return view as? UIButton }
        for child in view.subviews {
            if let match = button(id, in: child) { return match }
        }
        return nil
    }

    @Test func stableIDsDoNotMaskChangedNamesOrTagDestinations() throws {
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let creators = UIKitVideoJointCreatorsCell(frame: .zero)
        for name in ["Original", "Updated"] {
            let member = VideoInfo.StaffMember(mid: 7, title: "Editor", name: name, face: "")
            creators.configure(staff: [member], horizontalInset: 16, onOpenUser: { _ in })
            #expect(descendants(creators).contains { $0.accessibilityLabel == "\(name), Editor" })
        }
        let description = UIKitVideoDescriptionCell(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        var jumps: [String] = []
        for path in ["first", "second"] {
            let tag = VideoTag(tagId: 7, tagName: "Tag", tagType: nil, musicId: nil, jumpUrl: path)
            description.configure(desc: "", descLinks: [:], musicTags: [], normalTags: [tag], horizontalInset: 16,
                                  onToggleCollapse: {}, onOpenURL: { _ in }, onSelectMusic: { _ in },
                                  onSelectTag: { jumps.append($0.jumpUrl ?? "") })
            let tagButton = try #require(descendants(description).compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == "Tag" })
            tagButton.sendActions(for: .touchUpInside)
        }
        #expect(jumps == ["first", "second"])
    }

    @Test func episodeEntryResizesAndClearsCallbacks() throws {
        let episode = UIKitVideoDockedEpisodeBarCell.Model(actionTitle: "选集", sectionTitle: "分P",
            progressBadge: "P100/180", durationText: nil, currentItemTitle: String(repeating: "长标题", count: 20),
            horizontalInset: 16)
        var taps = 0
        let row = UIKitVideoDockedEpisodeBarCell(frame: .zero)
        row.configure(model: episode) { taps += 1 }
        for category: UIContentSizeCategory in [.large, .accessibilityExtraLarge] {
            row.traitOverrides.preferredContentSizeCategory = category
            row.updateTraitsIfNeeded()
            let size = row.contentView.systemLayoutSizeFitting(CGSize(width: 320, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            #expect(size.height >= 44)
            row.frame.size = size
            row.layoutIfNeeded()
            let open = try #require(row.contentView.subviews.compactMap { $0 as? UIButton }.first)
            #expect(open.frame.width == 288)
            open.sendActions(for: .touchUpInside)
        }
        let cell = UIKitVideoCreatorActionsCell(frame: CGRect(x: 0, y: 0, width: 660, height: 180))
        var model = creator(.hero)
        model.heroEpisode = episode
        cell.onOpenEpisodes = { taps += 1 }
        cell.configure(model: model, onOpenUser: {}, onToggleFollow: {}, onToggleLike: {},
                       onTripleCombo: {}, onTapCoin: {}, onTapFavorite: {}, onTapShare: {}, onToggleWatchLater: {})
        cell.layoutIfNeeded()
        let entry = try #require(button("videoDetail.heroEpisode", in: cell))
        #expect(!entry.isHidden && entry.configuration?.title == "选集 P100/180")
        entry.sendActions(for: .touchUpInside)
        cell.prepareForReuse()
        entry.sendActions(for: .touchUpInside)
        #expect(taps == 3)
    }

    @Test func heroReconfiguresAndClearsCallbacks() throws {
        let cell = UIKitVideoCreatorActionsCell(frame: CGRect(x: 0, y: 0, width: 900, height: 116))
        var actions: [String] = []
        cell.onComments = { actions.append("comments") }
        cell.onToggleTitle = { actions.append("title") }
        func render(_ presentation: DetailStagePresentation?, comments: Int? = 20) {
            cell.configure(model: creator(presentation, comments: comments), onOpenUser: {}, onToggleFollow: {},
                           onToggleLike: {}, onTripleCombo: {}, onTapCoin: {}, onTapFavorite: {}, onTapShare: {},
                           onToggleWatchLater: {})
            cell.layoutIfNeeded()
        }
        render(.hero)
        let title = try #require(button("videoDetail.heroTitle", in: cell))
        let comments = try #require(button("videoDetail.comments", in: cell))
        #expect(!title.isHidden && !comments.isHidden)
        #expect(comments.accessibilityValue == "20")
        title.sendActions(for: .touchUpInside)
        comments.sendActions(for: .touchUpInside)
        render(.hero, comments: nil)
        #expect(comments.isHidden)
        render(.stage)
        #expect(title.isHidden && comments.isHidden)
        render(nil)
        #expect(title.isHidden && comments.isHidden)
        cell.prepareForReuse()
        comments.sendActions(for: .touchUpInside)
        title.sendActions(for: .touchUpInside)
        #expect(actions == ["title", "comments"])
    }

    @Test func authorAndActionsAdaptToColumnWidth() throws {
        let cell = UIKitVideoCreatorActionsCell(frame: .zero)
        let variants: [(CGFloat, DetailStagePresentation?)] = [(1000, .hero), (650, .hero), (500, .stage), (375, nil)]
        for (width, mode) in variants {
            cell.frame = CGRect(x: 0, y: 0, width: width, height: 120)
            cell.configure(model: creator(mode, width: width), onOpenUser: {}, onToggleFollow: {}, onToggleLike: {},
                           onTripleCombo: {}, onTapCoin: {}, onTapFavorite: {}, onTapShare: {}, onToggleWatchLater: {})
            let size = cell.contentView.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            cell.frame.size = size
            cell.layoutIfNeeded()
            let share = try #require(button("videoDetail.share", in: cell))
            let coin = cell.coinAnchorView
            func author(_ root: UIView) -> UILabel? {
                if root.accessibilityIdentifier == "videoDetail.authorName" { return root as? UILabel }
                for child in root.subviews { if let match = author(child) { return match } }
                return nil
            }
            let name = try #require(author(cell))
            #expect(name.bounds.width >= 60)
            if width == 650 {
                #expect(coin.convert(coin.bounds, to: cell).minY >= name.convert(name.bounds, to: cell).maxY)
            }
            #expect(share.bounds.width >= 44 && coin.bounds.width >= 44)
            #expect(!share.frame.intersects(coin.frame))
            #expect(size.height >= 90)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let render = UIGraphicsImageRenderer(bounds: cell.bounds, format: format).image {
                UIColor.systemGroupedBackground.setFill()
                $0.fill(cell.bounds)
                cell.layer.render(in: $0.cgContext)
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("detail-\(Int(width)).png")
            try render.pngData()?.write(to: file)
            print("Detail render: \(file.path)")
        }
    }

    private var actions: UIKitVideoDetailActions {
        UIKitVideoDetailActions(onToggleDescription: {}, onOpenAISummary: { _, _ in }, onOpenUser: { _ in },
            onToggleFollow: {}, onToggleLike: {}, onTripleCombo: {}, onCoin: { _ in }, onPresentFavorite: {},
            onShare: { _ in }, onToggleWatchLater: {}, onOpenURL: { _ in }, onSelectMusic: { _ in },
            onSelectTag: { _ in }, onOpenPartsSheet: {}, onOpenSeasonSheet: {}, onOpenComments: {}, onRetry: {})
    }

    private var payload: UIKitVideoDetailHeaderPayload {
        UIKitVideoDetailHeaderPayload(info: nil, cid: 0, staff: [], desc: "", descLinks: [:],
                                      musicTags: [], normalTags: [], canChooseTwoCoins: false)
    }

    private func render(_ controller: VideoDetailColumnController, layout: VideoDetailColumnController.Layout,
                        comments: Bool = false, immersive: Bool = false,
                        summary: VideoDetailColumnController.Summary? = nil) {
        controller.update(layout: layout, commentsPresented: comments, immersive: immersive, summary: summary,
                          scrollToTop: 0, rows: [], payload: payload, related: .empty,
                          cover: .init(aspect: .sixteenByNine, display: .fill), actions: actions,
                          onScroll: { _ in }, onHeroHeight: { _ in }, onSelect: { _ in })
        controller.view.layoutIfNeeded()
    }

    @Test func columnReusesListAcrossPhoneHeroAndStageAndPassesThroughCoveredAreas() throws {
        let page = VideoDetailColumnController()
        page.view.semanticContentAttribute = .forceLeftToRight
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let phone = VideoDetailColumnController.Layout(compactTop: 47, expandedInset: 240, visibleInset: 180,
                                                      bottomInset: 34, hasPlaylist: true)
        render(page, layout: phone)
        let child = try #require(page.children.first as? VideoDetailCollectionViewController)
        let list = try #require(child.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(child.view.frame == CGRect(x: 0, y: 47, width: 390, height: 797))
        #expect(list.contentInset.bottom == 134)
        #expect(page.view.hitTest(CGPoint(x: 50, y: 10), with: nil) == nil)
        render(page, layout: phone, comments: true)
        #expect(!child.view.isHidden && child.view.accessibilityElementsHidden)
        #expect(page.view.hitTest(CGPoint(x: 50, y: 500), with: nil) == nil)
        render(page, layout: phone, immersive: true)
        #expect(child.view.isHidden && !child.view.isUserInteractionEnabled)

        page.view.frame.size = CGSize(width: 1100, height: 800)
        for mode in [DetailStagePresentation.hero, .stage] {
            let geometry = DetailStageLayout.geometry(for: mode, containerSize: page.view.bounds.size)
            let layout = VideoDetailColumnController.Layout(presentation: mode, geometry: geometry,
                                                           containerHeight: 800, bottomInset: 20, hasPlaylist: false)
            render(page, layout: layout, comments: true)
            #expect(page.children.count == 1 && page.children.first === child)
            #expect(!child.view.isHidden && child.view.isUserInteractionEnabled && !child.view.accessibilityElementsHidden)
            #expect(child.view.frame == CGRect(x: geometry.columnOriginX, y: 0, width: geometry.columnWidth, height: 800))
            #expect(list.contentInset.bottom == (mode == .hero ? 324 : 44))
        }
        #expect(page.view.hitTest(CGPoint(x: 1050, y: 710), with: nil) == nil)
        #expect(page.view.hitTest(CGPoint(x: 200, y: 710), with: nil) != nil)
        page.detach()
        page.detach()
        render(page, layout: phone)
        #expect(page.children.isEmpty && child.view.superview == nil)
    }

    @Test func summaryLoadsOnlyWhileVisibleAndRetiresOldRequests() async {
        var started: [Int] = []
        var cancelled: [Int] = []
        let page = VideoDetailColumnController { request in
            started.append(request.cid)
            do { try await Task.sleep(for: .seconds(60)) }
            catch { cancelled.append(request.cid) }
        }
        defer { page.detach() }
        let layout = VideoDetailColumnController.Layout(compactTop: 0, expandedInset: 200, visibleInset: 200,
                                                        bottomInset: 0, hasPlaylist: false)
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        func show(_ cid: Int) {
            render(page, layout: layout, summary: .init(bvid: "test", cid: cid, upMid: 1))
        }
        func appear(_ visible: Bool) {
            page.beginAppearanceTransition(visible, animated: false)
            page.endAppearanceTransition()
        }
        func waitUntil(_ ready: () -> Bool) async {
            for _ in 0..<100 {
                if ready() { return }
                await Task.yield()
            }
        }
        show(1)
        await Task.yield()
        #expect(started.isEmpty)
        appear(true)
        await waitUntil { started.count == 1 }
        show(1)
        await Task.yield()
        #expect(started == [1] && cancelled.isEmpty)
        show(2)
        await waitUntil { started.count == 2 && cancelled.count == 1 }
        #expect(started == [1, 2] && cancelled == [1])
        appear(false)
        await waitUntil { cancelled.count == 2 }
        #expect(cancelled == [1, 2])
        appear(true)
        await waitUntil { started.count == 3 }
        page.detach()
        await waitUntil { cancelled.count == 3 }
        #expect(started == [1, 2, 2] && cancelled == started)
    }

    @Test func stageAndPhoneReportOppositeScrollDirections() throws {
        let page = VideoDetailCollectionViewController()
        page.view.frame = CGRect(x: 0, y: 0, width: 768, height: 800)
        let list = try #require(page.view.subviews.compactMap { $0 as? UICollectionView }.first)
        var offsets: [CGFloat] = []
        let modes: [DetailStagePresentation?] = [.hero, .stage, nil]
        for mode in modes {
            page.update(presentation: mode, onHeroHeight: { _ in }, topInset: 300, fadeTopInset: 300,
                        bottomSpacer: 500, horizontalInset: 16, scrollToTopTrigger: 0,
                        headerRows: [.creatorActions(creator(mode))], headerPayload: payload,
                        relatedState: .placeholder(count: 4), coverPresentation: .init(aspect: .sixteenByNine, display: .fill),
                        onScrollOffset: { offsets.append($0) }, onSelectVideo: { _ in }, actions: actions)
            page.view.layoutIfNeeded()
            list.layoutIfNeeded()
            #expect(list.numberOfItems(inSection: 1) == 4)
            let first = try #require(list.layoutAttributesForItem(at: .init(item: 0, section: 1)))
            #expect((abs(first.size.width - VideoDetailLayoutMetrics.shelfCardWidth) < 1) == (mode != nil))
            #expect((page.view.layer.mask != nil) == (mode != nil))
            list.contentOffset.y = 60 - list.contentInset.top
            page.scrollViewDidScroll(list)
            #expect(offsets.last == (mode == nil ? -60 : 60))
        }
        page.detach()
        let count = offsets.count
        list.contentOffset.y = 120
        page.scrollViewDidScroll(list)
        #expect(offsets.count == count)
    }
}
