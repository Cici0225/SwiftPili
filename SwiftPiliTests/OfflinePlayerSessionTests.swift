import SwiftData
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Offline player session lifecycle")
struct OfflinePlayerSessionTests {
	@Test("Standard view restores the inline page and closes fullscreen in one action",
		  arguments: [false, true], [false, true])
	func collapseToStandardView(immersive: Bool, fullscreen: Bool) {
		var page = OfflinePlayerPageState(isImmersive: immersive)
		var hostOpen = fullscreen
		var inlineCollapses = 0
		var hostExits = 0
		#expect(page.stage(hasItem: true, isSplit: true, isActive: true) == .inline)

		func collapse() {
			OfflinePlayerSession.collapseToStandardView(
				page: page, isFullscreen: hostOpen,
				collapseInline: {
					inlineCollapses += 1
					page.collapse(downloadID: "current")
				},
				exitFullscreen: {
					#expect(!page.isImmersive)
					hostExits += 1
					hostOpen = false
				}
			)
		}

		collapse()
		#expect(!hostOpen)
		#expect(page.stage(hasItem: true, isSplit: false, isActive: true) == .inline)
		collapse()
		#expect(inlineCollapses == (immersive ? 1 : 0))
		#expect(hostExits == (fullscreen ? 1 : 0))
	}

	@Test func slotTracksWindowMovementAndReplacement() {
		let geometry = OfflineSlotGeometry()
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
		let parent = UIView(frame: window.bounds)
		window.addSubview(parent)
		let slot = UIView(frame: CGRect(x: 0, y: 40, width: 390, height: 220))
		parent.addSubview(slot)
		geometry.bind(slot)
		#expect(geometry.changed(in: window))
		geometry.bind(slot)
		#expect(!geometry.changed(in: window))
		parent.center.y += 32
		#expect(geometry.changed(in: window))
		let replacement = UIView(frame: slot.frame)
		parent.addSubview(replacement)
		geometry.bind(replacement)
		geometry.unbind(slot)
		#expect(!geometry.changed(in: UIWindow(frame: window.bounds)))
		#expect(geometry.changed(in: window))
		geometry.unbind(replacement)
		#expect(!geometry.changed(in: window))
	}

	@Test func neighbourPairMovesAndSettlesTogether() {
		let surface = OfflineNeighbourSurface()
		let size = CGSize(width: 390, height: 800)
		surface.update(previous: nil, next: nil, size: size, budget: .zero,
					   stride: 820, offset: 0, scale: 2)
		let previous = PortraitPagerCoverView()
		let next = PortraitPagerCoverView()
		previous.tag = 1
		next.tag = 2
		surface.addSubview(previous)
		surface.addSubview(next)
		surface.moveCovers(to: -120)
		#expect(previous.frame == CGRect(x: 0, y: -940, width: 390, height: 800))
		#expect(next.frame == CGRect(x: 0, y: 700, width: 390, height: 800))
		surface.moveCovers(to: 0)
		#expect(previous.frame.minY == -820 && next.frame.minY == 820)
	}

	@Test func neighbourDragTargetsOnlyCurrentSurface() {
		let drag = OfflineNeighbourDrag()
		let old = OfflineNeighbourSurface()
		let current = OfflineNeighbourSurface()
		old.bind(drag)
		current.bind(drag)
		old.detach()
		let cover = PortraitPagerCoverView()
		cover.tag = 2
		current.update(previous: nil, next: nil, size: CGSize(width: 390, height: 800),
					   budget: .zero, stride: 800, offset: 0, scale: 2)
		current.addSubview(cover)
		drag.move(to: -120)
		#expect(cover.frame.minY == 680)
		current.detach()
		drag.move(to: -200)
		#expect(cover.frame.minY == 680)
		#expect(drag.surface == nil)
	}

	@Test func neighbourFramesFollowDragAndFallbackHeight() {
		let size = CGSize(width: 390, height: 800)
		let previous = OfflineNeighbourSurface.coverFrame(size: size, stride: 0, offset: 50, previous: true)
		let next = OfflineNeighbourSurface.coverFrame(size: size, stride: 820, offset: -50, previous: false)
		#expect(previous == CGRect(x: 0, y: -750, width: 390, height: 800))
		#expect(next == CGRect(x: 0, y: 770, width: 390, height: 800))
	}

	private func makeSession() -> OfflinePlayerSession {
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		let route = Route.offlinePlayer("missing")
		coordinator.navigate(to: route)
		return OfflinePlayerSession(pagingContext: .single("missing"),
									routePosition: coordinator.playerRoutePosition(for: route),
									coordinator: coordinator, downloads: [], regularWidth: false)
	}

	private func mount(_ session: OfflinePlayerSession) -> OfflinePlayerSessionController {
		let controller = OfflinePlayerSessionController(session: session)
		controller.beginAppearanceTransition(true, animated: false)
		controller.endAppearanceTransition()
		return controller
	}

	@Test("The download count does not change the selected iPad layout")
	func singleDownloadLayout() throws {
		let (container, session, first) = try makeLibrarySession()
		let second = sampleDownload(cid: 2)
		container.mainContext.insert(second)
		try container.mainContext.save()
		let size = CGSize(width: 1194, height: 834)
		session.inlineContainerSize = size
		session.update(downloads: [first, second], regularWidth: true)
		session.detailStage.transition(to: .stage, isWideLayout: true, motion: .current)
		let layout = session.stageLayout(size: size, stage: .inline)
		session.update(downloads: [first], regularWidth: true)
		#expect(session.detailStage.presentation == .stage)
		#expect(session.stageLayout(size: size, stage: .inline) == layout)
		session.update(downloads: [first, second], regularWidth: true)
		#expect(session.stageLayout(size: size, stage: .inline) == layout)
	}

	private func sampleDownload(cid: Int) -> DownloadedVideo {
		DownloadedVideo(aid: 1, bvid: "BV1", cid: cid, title: "Test", coverURL: "", ownerName: "UP",
						durationSeconds: 60, qualityCode: 80, qualityLabel: "1080P", codecs: "",
						folderName: UUID().uuidString, hasSeparateAudio: false, fileSizeBytes: 1)
	}

	private func makeLibrarySession() throws -> (ModelContainer, OfflinePlayerSession, DownloadedVideo) {
		let config = ModelConfiguration(isStoredInMemoryOnly: true)
		let container = try ModelContainer(for: DownloadedVideo.self, configurations: config)
		let first = sampleDownload(cid: 1)
		container.mainContext.insert(first)
		try container.mainContext.save()
		let session = OfflinePlayerSession(pagingContext: .single(first.id), routePosition: nil,
										   coordinator: AppCoordinator(playbackHookProvider: { nil }),
										   downloads: [first], regularWidth: false)
		return (container, session, first)
	}

	@Test("The pinned playhead can extend below the offline video without unclipping the movie")
	func offlinePlayheadClearance() throws {
		let (container, session, _) = try makeLibrarySession()
		defer { withExtendedLifetime(container) {} }
		let controller = OfflinePlayerSessionController(session: session)
		let size = CGSize(width: 390, height: 844)
		session.inlineContainerSize = size
		controller.view.frame.size = size
		defer { controller.tearDown() }
		var stage = OfflinePlayerSessionController.Stage(session)
		stage.layout = session.stageLayout(size: size, stage: .inline)
		controller.render(stage) { $0() }
		let viewport = try #require(controller.children.compactMap { $0 as? PlayerViewportController }.first)
		let slot = try #require(viewport.view.superview)
		#expect(!slot.clipsToBounds && viewport.stage.view.clipsToBounds)
		let strip = InlineSeekStripView(frame: CGRect(x: 0, y: slot.bounds.height - CompactSeekBar.rowHeight,
													  width: slot.bounds.width, height: CompactSeekBar.rowHeight))
		slot.addSubview(strip)
		strip.configure(.init(progress: 0.5, prominent: true, pinned: true), visible: true, animation: nil)
		strip.layoutIfNeeded()
		let thumb = try #require(strip.bar.subviews.compactMap { $0 as? UILabel }.first)
		#expect(thumb.convert(thumb.bounds, to: slot).maxY > slot.bounds.maxY)
		stage.layout = session.stageLayout(size: size, stage: .immersive)
		controller.render(stage) { $0() }
		#expect(slot.clipsToBounds)
		stage.layout = session.stageLayout(size: size, stage: .inline)
		controller.render(stage) { $0() }
		#expect(!slot.clipsToBounds)
	}

	@Test("Missing files never claim playback, but the active route still has a working Back action")
	func unavailable() {
		let session = makeSession()
		let controller = mount(session)
		defer { controller.tearDown() }
		#expect(session.ownerLease == nil)
		#expect(session.stage == .unavailable(.missing))
		#expect(session.pagingNeighbours.previous == nil)
		#expect(session.pagingNeighbours.next == nil)
		#expect(!session.showsFallbackDanmaku(enabled: true))
		#expect(session.presentationContext == nil)
		#expect(session.isActiveOfflineRoute)
		session.playerPageNavigation.onBack()
		#expect(!session.isActiveOfflineRoute)
	}

	@Test("Dismantling a replaced UIKit attachment cannot retire the new one")
	func replacement() {
		let session = makeSession()
		let first = mount(session)
		let second = mount(session)
		defer { second.tearDown() }
		first.beginAppearanceTransition(false, animated: false)
		first.endAppearanceTransition()
		first.tearDown()
		#expect(first.page.parent == nil)
		#expect(second.page.parent === second)
		session.playerPageNavigation.onHome()
		#expect(!session.isActiveOfflineRoute)
	}

	@Test func widthChangePreservesDragUntilHeightChanges() {
		var reducer = PortraitPagingReducer(itemCount: 2, initialIndex: 0)
		let drag = OfflineNeighbourDrag()
		let playerOffset = PortraitDragOffsetBox()
		reducer.updateContainerHeight(844)
		let began = reducer.beginDrag()
		#expect(began)
		playerOffset.y = reducer.dragOffset(for: -120)
		drag.move(to: playerOffset.y)

		reducer.updateContainerHeight(844)
		reducer.noteCoverResolution(width: 430, height: 844)
		drag.reconcileLayout(reducer, playerOffset: playerOffset)
		#expect(playerOffset.y == -120)
		#expect(drag.offset == -120)

		reducer.updateContainerHeight(600)
		drag.reconcileLayout(reducer, playerOffset: playerOffset)
		#expect(playerOffset.y == 0)
		#expect(drag.offset == 0)
	}

	@Test func pagingLayoutLifetime() {
		let session = makeSession()
		let first = UUID()
		let second = UUID()
		let size = CGSize(width: 390, height: 844)
		session.appear(first)
		session.updateImmersiveViewportSize(size, from: first)
		let original = session.pagingLayoutRevision
		session.updateImmersiveViewportSize(size, from: first)
		#expect(session.pagingLayoutRevision == original)
		session.appear(second)
		let replacement = session.pagingLayoutRevision
		#expect(replacement != original)
		session.updateImmersiveViewportSize(CGSize(width: 320, height: 600), from: first)
		session.disappear(first, sceneActive: false)
		#expect(session.pagingLayoutRevision == replacement)
		#expect(session.offlineImmersiveStageSize == size)
		session.disappear(second, sceneActive: false)
		#expect(session.pagingLayoutRevision != replacement)
	}

	@Test func viewportFollowsAppearanceNotPreloading() throws {
		let session = makeSession()
		let target = PlayerViewportTarget()
		let first = OfflinePlayerSessionController(session: session, target: target)
		let next = OfflinePlayerSessionController(session: session, target: target)
		defer { next.tearDown(); first.tearDown() }

		first.beginAppearanceTransition(true, animated: false)
		first.endAppearanceTransition()
		let original = try #require(target.controller)
		next.loadViewIfNeeded()
		#expect(target.controller === original)

		first.beginAppearanceTransition(false, animated: false)
		next.beginAppearanceTransition(true, animated: false)
		first.endAppearanceTransition()
		next.endAppearanceTransition()
		#expect(target.controller?.parent === next)

		next.beginAppearanceTransition(false, animated: false)
		first.beginAppearanceTransition(true, animated: false)
		next.endAppearanceTransition()
		first.endAppearanceTransition()
		next.tearDown()
		#expect(target.controller === original)
	}

	@Test("Only the attached controller can refresh the immersive viewport")
	func viewportReplacement() async {
		let session = makeSession()
		let first = mount(session)
		let second = mount(session)
		defer { first.tearDown(); second.tearDown() }
		let size = CGSize(width: 390, height: 844)
		second.view.frame = CGRect(origin: .zero, size: size)
		second.updateMotion(.current, environment: .init())
		await withCheckedContinuation { continuation in
			DispatchQueue.main.async { continuation.resume() }
		}
		first.view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
		first.view.layoutIfNeeded()
		first.updateMotion(.current, environment: .init())
		await withCheckedContinuation { continuation in
			DispatchQueue.main.async { continuation.resume() }
		}
		#expect(session.offlineImmersiveStageSize == size)
		#expect(session.pagingReducer.containerHeight == size.height)
		#expect(session.inlineContainerSize == size)
	}

	@Test("Covered and dismantled pages cannot close the top route")
	func staleNavigation() {
		let session = makeSession()
		let page = mount(session)
		let actions = session.playerPageNavigation
		session.coordinator.navigate(to: .userSpace(42))
		actions.onBack()
		actions.onHome()
		#expect(session.coordinator.stack(for: .home).last == .userSpace(42))
		session.coordinator.goBack()
		#expect(session.isActiveOfflineRoute)
		page.tearDown()
		actions.onBack()
		actions.onHome()
		#expect(session.isActiveOfflineRoute)
	}

	@Test("The selected download and owner identity survive viewport and size class changes")
	func selection() throws {
		let items = ["a", "b", "c"].map { OfflinePortraitPagingItem(downloadID: $0, preview: .init(title: $0)) }
		let context = try #require(OfflinePortraitPagingContext(items: items, selectedID: "b"))
		let session = OfflinePlayerSession(pagingContext: context, routePosition: nil,
										   coordinator: AppCoordinator(playbackHookProvider: { nil }),
										   downloads: [], regularWidth: false)
		let owner = session.owner
		#expect(session.pagingReducer.currentIndex == 1)
		session.updateImmersiveViewportSize(CGSize(width: 390, height: 844))
		session.update(downloads: [], regularWidth: true)
		session.updateImmersiveViewportSize(CGSize(width: 1000, height: 700))
		#expect(session.pagingReducer.currentIndex == 1)
		#expect(session.pagingReducer.previousIndex == 0)
		#expect(session.pagingReducer.nextIndex == 2)
		#expect(session.owner == owner)
		#expect(session.pagingSink == nil)
	}
}
