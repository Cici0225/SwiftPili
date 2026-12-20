import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
func mountOfflineTestPage(_ page: UIViewController, size: CGSize) throws -> UIWindow {
	let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
	let window = UIWindow(windowScene: scene)
	let host = UIViewController()
	window.rootViewController = host
	host.addChild(page)
	page.view.frame = CGRect(origin: .zero, size: size)
	host.view.addSubview(page.view)
	page.didMove(toParent: host)
	window.isHidden = false
	return window
}

// Exercise duration and progress contrast over light and dark artwork without network requests.
@MainActor
func installOfflineSampleCovers(in root: UIView, offset: Int = 0) {
	let colors: [(UIColor, UIColor)] = [(.systemCyan, .systemTeal), (.systemOrange, .systemIndigo), (.white, .systemBlue)]
	var index = offset
	func visit(_ view: UIView) {
		guard !view.isHidden else { return }
		if let cover = view as? UIKitCoverBoxView {
			let pair = colors[index % colors.count]
			index += 1
			let size = CGSize(width: 240, height: 135)
			cover.imageView.image = UIGraphicsImageRenderer(size: size).image { context in
				let layer = CAGradientLayer()
				layer.colors = [pair.0.cgColor, pair.1.cgColor]
				layer.frame = CGRect(origin: .zero, size: size)
				layer.render(in: context.cgContext)
				UIColor.white.withAlphaComponent(0.8).setFill()
				UIBezierPath(ovalIn: CGRect(x: 142, y: 22, width: 41, height: 41)).fill()
				for index in 0..<3 {
					UIColor.black.withAlphaComponent(0.21).setFill()
					UIBezierPath(ovalIn: CGRect(x: -120 + index * 115, y: 70 + (index % 2) * 16, width: 300, height: 170)).fill()
				}
			}
			return
		}
		view.subviews.forEach { visit($0) }
	}
	visit(root)
}

@MainActor
@Suite("Offline metadata and queue")
struct OfflineMetadataTests {
	private func queue(_ count: Int) -> PlaybackQueueContext {
		let items = (0..<count).map { index in
			PlaybackQueueItem(id: "item\(index)", aid: index + 1, cid: 12, title: "Clip \(index)", artist: "UP",
				originRoute: .offlinePlayer("item\(index)"), originScreenRoute: .offline(.single("item\(index)")))
		}
		return PlaybackQueueContext(kind: .offline(name: "Offline"), items: items)
	}

	@Test("Only the offline queue uses the drag handle and completion checkmark")
	func reorderActions() {
		var current = queue(3)
		#expect(current.reorderAction(isEditing: false).symbol == "line.3.horizontal")
		#expect(current.reorderAction(isEditing: true).symbol == "checkmark")
		current.kind = .playlist(name: "Playlist")
		let online = current.reorderAction(isEditing: false)
		#expect(online.title == String(localized: "Reorder"))
		#expect(online.symbol == "arrow.up.arrow.down")
		#expect(current.reorderAction(isEditing: true).title == String(localized: "Done Reordering"))
	}

	@Test("Deleting at the end obeys the playback mode and stop timer")
	func deletionSuccessor() {
		var list = queue(3)
		func successor(_ mode: PlaybackOrder = .playNext, stopAtEnd: Bool = false) -> String? {
			OfflinePlayerSession.successorAfterDeletion(queue: list, playbackOrder: mode, stopAtEnd: stopAtEnd)
		}
		#expect(successor() == "item1")
		#expect(successor(.loopOne) == nil)
		#expect(successor(.pauseAtEnd) == nil)
		#expect(successor(stopAtEnd: true) == nil)
		list.currentIndex = 2
		#expect(successor() == nil)
		list = list.settingOrderMode(.loopList)
		#expect(successor() == "item0")
		list = list.settingOrderMode(.shuffle)
		#expect(successor() == list.upNextItem?.id)
		#expect(successor() != "item2")
		list = queue(1).settingOrderMode(.loopList)
		#expect(successor() == nil)
	}

	@Test("Offline drawer offers all offline playback modes and hides Close when embedded")
	func embeddedOrder() throws {
		let player = PlayerViewModel.shared
		let previous = player.playbackQueue
		let drawer = PlaylistDrawerController(player: player)
		drawer.embeddedInPanel = true
		defer {
			drawer.detach()
			player.playbackQueue = previous
			player.syncPlaybackQueueCallbacks()
		}
		player.playbackQueue = queue(3)
		drawer.loadViewIfNeeded()
		let items = try #require(drawer.navigationItem.rightBarButtonItems)
		#expect(items.count == 1)
		let menu = try #require(items.first?.menu?.children.first as? UIMenu)
		#expect(menu.children.count == OfflinePlaylistOrderOption.allCases.count)
		drawer.setEditing(true, animated: false)
		#expect(drawer.navigationItem.rightBarButtonItems?.count == 2)
	}

	private func buttons(_ view: UIView) -> [UIButton] {
		(view as? UIButton).map { [$0] } ?? view.subviews.flatMap { buttons($0) }
	}

	private func button(_ id: String, in view: UIView) throws -> UIButton {
		try #require(buttons(view).first { $0.accessibilityIdentifier == id })
	}

	@Test("The shared queue drawer preserves active identity and rejects stale edits")
	func mutations() {
		let player = PlayerViewModel.shared
		let prior = player.playbackQueue
		let page = PlaylistDrawerController(player: player)
		defer {
			page.detach()
			player.playbackQueue = prior
			player.syncPlaybackQueueCallbacks()
		}
		player.playbackQueue = queue(3)
		page.loadViewIfNeeded()
		let first = IndexPath(row: 0, section: 0), last = IndexPath(row: 2, section: 0)
		page.setEditing(true, animated: false)
		#expect(page.isEditing)
		page.tableView(page.tableView, moveRowAt: first, to: last)
		#expect(player.playbackQueue?.items.map(\.id) == ["item1", "item2", "item0"])
		#expect(player.playbackQueue?.currentItem?.id == "item0")
		page.tableView(page.tableView, commit: .delete, forRowAt: first)
		#expect(player.playbackQueue?.items.map(\.id) == ["item2", "item0"])
		let replacement = queue(2)
		player.playbackQueue = replacement
		page.tableView(page.tableView, commit: .delete, forRowAt: first)
		page.tableView(page.tableView, moveRowAt: last, to: first)
		#expect(player.playbackQueue == replacement)
	}

	@Test("Only the episode directory appears inline, regardless of queue length")
	func episodeDirectoryWithoutDuplicateQueue() throws {
		let page = OfflineMetadataController()
		let window = try mountOfflineTestPage(page, size: CGSize(width: 390, height: 640))
		defer { page.tearDown(); window.isHidden = true }
		var openedQueue = 0, openedEpisodes = 0
		var data = OfflineMetadata(title: "Local title", ownerName: "", qualityLabel: "", fileSizeBytes: 0,
								   playlistQueue: queue(3), onOpenQueue: { openedQueue += 1 },
								   onOpenEpisodes: { openedEpisodes += 1 })
		var snapshot = OfflineDetailSnapshot()
		snapshot.episodes = (1...3).map { index in
			BatchDownloadEpisodeItem(aid: 1, bvid: "BV1", cid: index, indexLabel: "P\(index)", title: "Lesson \(index)",
									 durationSeconds: 60, coverURL: "", ownerName: "UP")
		}
		data.snapshot = snapshot
		data.currentCID = 2
		page.update(data)
		page.view.layoutIfNeeded()
		let list = page.collectionView
		list.layoutIfNeeded()
		#expect(list.numberOfItems(inSection: 0) == 3)
		let cell = try #require(list.cellForItem(at: IndexPath(item: 2, section: 0)) as? VideoEpisodeCardCell)
		let entry = try #require(buttons(cell).first)
		entry.sendActions(for: .touchUpInside)
		#expect(openedQueue == 0 && openedEpisodes == 1)
		data.playlistQueue = queue(1)
		page.update(data)
		#expect(list.numberOfItems(inSection: 0) == 3)
		#expect(list.numberOfItems(inSection: 1) == 0)
		#expect(list.window === window)
	}

	@Test("Offline detail shares title, description, creator and related cells with online playback")
	func actionsAndDiscovery() throws {
		#expect(OfflinePlaylistOrderOption.current(playbackOrder: .pauseAtEnd, playlistOrderMode: .sequential) == .pauseAtEnd)
		#expect(OfflinePlaylistOrderOption.pauseAtEnd.playlistOrderMode == nil)
		let page = OfflineMetadataController()
		let window = try mountOfflineTestPage(page, size: CGSize(width: 390, height: 680))
		defer { window.isHidden = true }
		var exported = 0, openedOriginal = 0, toggled = 0
		var selected: [String] = []
		let other = OfflineDiscoveryItem(id: "other", title: "Next", subtitle: "UP", durationSeconds: 60,
										 fileSizeBytes: 2_000_000, coverURL: "", progress: 0.4)
		var data = OfflineMetadata(
			title: "Main Clip", ownerName: "UP", qualityLabel: "1080P", fileSizeBytes: 4_000_000,
			onOpenOriginal: { openedOriginal += 1 }, canExport: true, onExport: { exported += 1 },
			sleepTimerOption: .minutes(15), sleepTimerBadge: "15:00", onSelectSleepTimer: { _ in },
			onToggleDeleteAfterWatching: { toggled += 1 }, canDeleteLocal: true, onDeleteLocal: {},
			playlistQueue: queue(3), onSelectOrderOption: { _ in }, otherDownloads: [other],
			onSelectOtherDownload: { selected.append($0) }, onOpenQueue: {}
		)
		var snapshot = OfflineDetailSnapshot()
		snapshot.desc = "Local description"
		snapshot.tags = ["Example", "Test"]
		data.snapshot = snapshot
		page.update(data)
		page.view.layoutIfNeeded()
		let list = page.collectionView
		list.layoutIfNeeded()
		#expect(list.cellForItem(at: .init(item: 0, section: 0)) is UIKitVideoTitleStatsCell)
		#expect(list.cellForItem(at: .init(item: 1, section: 0)) is UIKitVideoCreatorActionsCell)
		#expect(list.cellForItem(at: .init(item: 0, section: 1)) is UIKitGridVideoCell)
		#expect(list.numberOfItems(inSection: 1) == 1)
		let more = try button("offlinePlayer.more", in: list)
		let menu = try #require(more.menu?.children as? [UIAction])
		let export = try #require(menu.first { $0.title == String(localized: "Export") })
		#expect(menu.contains { $0.attributes.contains(.destructive) })
		more.sendAction(export)
		let timer = try button("offlinePlayer.sleepTimer", in: list)
		#expect(timer.menu != nil)
		let order = try button("offlinePlaylist.orderMenu", in: list)
		#expect(order.menu?.children.count == OfflinePlaylistOrderOption.allCases.count)
		try button("offlinePlayer.deleteAfterWatching", in: list).sendActions(for: .touchUpInside)
		try button("offlinePlayer.openOriginal", in: list).sendActions(for: .touchUpInside)
		list.delegate?.collectionView?(list, didSelectItemAt: .init(item: 0, section: 1))
		#expect(exported == 1 && toggled == 1 && openedOriginal == 1 && selected == ["other"])
		page.toggleDetailsExpanded()
		list.layoutIfNeeded()
		#expect(page.isDetailsExpanded)
		#expect(list.cellForItem(at: .init(item: 2, section: 0)) is UIKitVideoDescriptionCell)
		data.downloadID = "different"
		page.update(data)
		#expect(!page.isDetailsExpanded)
		more.sendAction(export)
		#expect(exported == 1)
		page.tearDown()
		#expect(list.delegate == nil && list.dataSource == nil)
	}

	@Test(arguments: [320, 390, 560, 900])
	func detailLayout(width: Int) throws {
		let mode: DetailStagePresentation? = width >= 800 ? .hero : (width >= 500 ? .stage : nil)
		let size = CGSize(width: width, height: 620)
		let page = OfflineMetadataController()
		let window = try mountOfflineTestPage(page, size: size)
		let online = VideoDetailCollectionViewController()
		let onlineWindow = try mountOfflineTestPage(online, size: size)
		defer {
			page.tearDown()
			online.detach()
			window.isHidden = true
			onlineWindow.isHidden = true
		}
		let videos = ["调色课 02｜怎样拍出清透自然的日常影像", "在京都等一场雪"].enumerated().map { index, title in
			OfflineDiscoveryItem(id: String(index), title: title, subtitle: index == 0 ? "光影研究所" : "冬日手记",
								 durationSeconds: 823, fileSizeBytes: 452_000_000, coverURL: "", quality: "1080P",
								 progress: index == 0 ? 0.42 : nil)
		}
		var data = OfflineMetadata(title: "从东京到镰仓，沿着海岸线坐一趟江之电", ownerName: "沿途放映室",
			qualityLabel: "1080P", fileSizeBytes: 530_000_000, codecs: "hev1.1.6.L120.90",
			videoWidth: 1920, videoHeight: 1080, bvid: "BV1xx411c7mD",
			hasOfflineDanmaku: true, hasOfflineSubtitles: true,
			onOpenOwner: {}, onOpenOriginal: {}, canExport: true, onExport: {}, onSelectSleepTimer: { _ in },
			deleteAfterWatching: width == 320, onToggleDeleteAfterWatching: {},
			canDeleteLocal: true, onDeleteLocal: {}, onSelectOrderOption: { _ in },
			otherDownloads: videos, presentation: mode, onOpenQueue: {})
		var snapshot = OfflineDetailSnapshot()
		snapshot.view = 181245
		snapshot.danmaku = 861
		snapshot.pubdate = 1_700_000_000
		data.snapshot = snapshot
		for host in [page as UIViewController, online] {
			host.overrideUserInterfaceStyle = .dark
			host.view.backgroundColor = .black
		}
		configureOnline(online, data: data, mode: mode, width: CGFloat(width))
		page.update(data)
		for view in [online.view!, page.view!] { view.layoutIfNeeded() }
		let offlineList = page.collectionView
		let onlineList = try #require(online.collectionView)
		for list in [onlineList, offlineList] { list.layoutIfNeeded() }
		let titlePath = IndexPath(item: mode == .hero ? 1 : 0, section: 0)
		let offlineTitle = try #require(offlineList.cellForItem(at: titlePath) as? UIKitVideoTitleStatsCell)
		let onlineTitle = try #require(onlineList.cellForItem(at: titlePath) as? UIKitVideoTitleStatsCell)
		#expect(abs(onlineTitle.frame.width - offlineTitle.frame.width) < 1)
		#expect(abs(onlineTitle.frame.height - offlineTitle.frame.height) < 1)
		let ids = ["offlinePlayer.sleepTimer", "offlinePlaylist.orderMenu", "offlinePlayer.deleteAfterWatching",
				   "offlinePlayer.openOriginal", "offlinePlayer.more"]
		let controls = try ids.map { try button($0, in: offlineList) }
		for control in controls {
			#expect(control.bounds.height >= 44 && control.bounds.width >= 44)
		}
		if mode == nil {
			let frames = controls.map { $0.convert($0.bounds, to: offlineList) }.sorted { $0.minX < $1.minX }
			for (left, right) in zip(frames, frames.dropFirst()) {
				#expect(abs(left.width - right.width) <= 1)
				#expect(left.maxX <= right.minX + 0.5)
			}
		}
		func capture(_ name: String, view: UIView) {
			view.layoutIfNeeded()
			installOfflineSampleCovers(in: view, offset: 1)
			let format = UIGraphicsImageRendererFormat()
			format.scale = 1
			let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).pngData {
				view.layer.render(in: $0.cgContext)
			}
			Attachment.record(image, named: "\(name)-\(width).png")
		}
		capture("Online-Discovery", view: online.view)
		capture("Offline-Discovery", view: page.view)
		data.playlistQueue = queue(3)
		page.update(data)
		offlineList.layoutIfNeeded()
		#expect(offlineList.numberOfItems(inSection: 0) == 2)
		#expect(!offlineList.visibleCells.contains { $0 is VideoEpisodeCardCell })
	}

	private func configureOnline(
		_ controller: VideoDetailCollectionViewController, data: OfflineMetadata,
		mode: DetailStagePresentation?, width: CGFloat
	) {
		let hero = mode == .hero
		let title = UIKitVideoTitleStatsCell.Model(
			title: data.title, canExpand: true, isExpanded: false,
			playsText: String(localized: "\(FormatUtils.viewCount(181245)) plays"),
			danmakuText: String(localized: "\(FormatUtils.viewCount(861)) danmaku"), onlineText: nil,
			timeAgoText: FormatUtils.timeAgo(from: 1_700_000_000), aiSummarySectionCount: nil,
			horizontalInset: 16, showsTitle: !hero
		)
		let creator = UIKitVideoCreatorActionsCell.Model(
			videoKey: data.bvid, ownerMid: 10, ownerName: data.ownerName, ownerAvatarURL: "", isFollowing: false,
			isFollowMutating: false, likeCount: 12345, coinCount: 3, favoriteCount: 89, shareCount: 0,
			isLiked: true, isCoined: false, isFavorited: false, hasShared: false, isInWatchLater: false,
			compactActions: mode == nil, horizontalInset: 16, presentation: mode,
			singleRow: mode != nil && UIKitVideoCreatorActionsCell.fitsSingleRow(width: width, inset: 16, hero: hero),
			heroTitle: hero ? title : nil, commentCount: hero ? 20 : nil
		)
		let rows: [UIKitVideoDetailHeaderRow] = hero
			? [.creatorActions(creator), .titleStats(title)] : [.titleStats(title), .creatorActions(creator)]
		let videos = data.otherDownloads.enumerated().map { index, video in
			VideoCard(aid: index + 1, bvid: "BV\(index)", title: video.title, pic: "", cover43: nil,
					  duration: video.durationSeconds, dimension: nil, owner: .init(mid: 1, name: video.subtitle, face: ""),
					  stat: .init(view: 12345, danmaku: 2, reply: 0, favorite: 3, coin: 1, share: 4, like: 5))
		}
		controller.update(
			presentation: mode, onHeroHeight: { _ in }, topInset: DetailPlayerGeometry.contentTopGap,
			fadeTopInset: DetailPlayerGeometry.contentTopGap, bottomSpacer: 24, horizontalInset: 16,
			scrollToTopTrigger: 0, headerRows: rows,
			headerPayload: .init(info: nil, cid: 0, staff: [], desc: "", descLinks: [:],
								 musicTags: [], normalTags: [], canChooseTwoCoins: false),
			relatedState: .content(videos), coverPresentation: CoverPresentationStore.shared.presentation,
			onScrollOffset: { _ in }, onSelectVideo: nil, actions: nil
		)
	}
}
