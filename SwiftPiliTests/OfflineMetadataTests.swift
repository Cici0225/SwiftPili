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
                for i in 0..<3 {
                    UIColor.black.withAlphaComponent(0.21).setFill()
                    UIBezierPath(ovalIn: CGRect(x: -120 + i * 115, y: 70 + (i % 2) * 16, width: 300, height: 170)).fill()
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

    @Test("Downward reorders use the queue insertion offset and stale callbacks cannot mutate the next queue")
    func mutations() {
        var current = queue(3)
        var removed: [String] = []
        var selected: [String] = []
        var offsets: [Int] = []
        let page = OfflineMetadataController()
        let data = OfflineMetadata(title: "Clip", ownerName: "UP", qualityLabel: "1080P", fileSizeBytes: 123,
            playlistQueue: current, currentQueue: { current }, onSelectQueueItem: { selected.append($0) },
            onMoveQueueItems: { source, offset in
                offsets.append(offset)
                current = current.movingItems(fromOffsets: source, toOffset: offset)
            }, onRemoveQueueItem: { removed.append($0) })
        page.update(data)
        let first = IndexPath(row: 0, section: 0), last = IndexPath(row: 2, section: 0)
        page.tableView(page.tableView, didSelectRowAt: first)
        let reorderTitle = page.edit.configuration?.attributedTitle.map { String($0.characters) }
        #expect(reorderTitle == String(localized: "Reorder Queue"))
        page.edit.sendActions(for: .touchUpInside)
        #expect(page.isEditing)
        let doneTitle = page.edit.configuration?.attributedTitle.map { String($0.characters) }
        #expect(doneTitle == String(localized: "Done"))
        page.tableView(page.tableView, didSelectRowAt: last)
        page.tableView(page.tableView, moveRowAt: first, to: last)
        #expect(offsets == [3])
        #expect(current.items.map(\.id) == ["item1", "item2", "item0"])
        #expect(current.currentItem?.id == "item0")
        page.tableView(page.tableView, commit: .delete, forRowAt: first)
        current = queue(2)
        page.tableView(page.tableView, commit: .delete, forRowAt: first)
        page.tableView(page.tableView, moveRowAt: last, to: first)
        page.setEditing(false, animated: false)
        page.tableView(page.tableView, didSelectRowAt: first)
        #expect(selected == ["item0"] && removed == ["item1"] && offsets == [3])
        page.tearDown()
        #expect(page.tableView.dataSource == nil)
    }

    @Test("A one-item queue hides redundant rows and exits editing")
    func singleItem() throws {
        let page = OfflineMetadataController()
        let window = try mountOfflineTestPage(page, size: CGSize(width: 320, height: 480))
        defer { window.isHidden = true }
        var data = OfflineMetadata(title: "Local title", ownerName: "", qualityLabel: "", fileSizeBytes: 0, playlistQueue: queue(3))
        page.update(data)
        page.setEditing(true, animated: false)
        #expect(page.isEditing && page.tableView.numberOfRows(inSection: 0) == 3)
        data.playlistQueue = queue(1)
        page.update(data)
        #expect(!page.isEditing && page.tableView.numberOfRows(inSection: 0) == 0)
        #expect(page.tableView.window === window)
        page.view.layoutIfNeeded()
        #expect((page.tableView.tableHeaderView?.frame.height ?? 0) > 0)
        page.tearDown()
    }

    @Test("Action strip, pauseAtEnd order option, and single-video discovery rows wire cleanly")
    func actionsAndDiscovery() throws {
        #expect(OfflinePlaylistOrderOption.current(playbackOrder: .pauseAtEnd, playlistOrderMode: .sequential) == .pauseAtEnd)
        #expect(OfflinePlaylistOrderOption.pauseAtEnd.playlistOrderMode == nil)

        let page = OfflineMetadataController()
        let window = try mountOfflineTestPage(page, size: CGSize(width: 390, height: 640))
        defer { window.isHidden = true }

        var exported = 0
        var toggledDelete = 0
        var openedOwner = 0
        var selectedOther: [String] = []
        var playedAll = 0
        let other = OfflineDiscoveryItem(
            id: "other-1", title: "Next Offline Clip", subtitle: "UP",
            durationSeconds: 120, fileSizeBytes: 2_000_000, coverURL: ""
        )
        var data = OfflineMetadata(
            title: "Main Clip", ownerName: "UP", qualityLabel: "1080P", fileSizeBytes: 4_000_000,
            codecs: "hev1.1.6.L120.90", videoWidth: 1920, videoHeight: 1080,
            addedAt: Date(timeIntervalSince1970: 1_700_000_000), bvid: "BV1xx411c7mD",
            hasOfflineDanmaku: true, hasOfflineSubtitles: true,
            onOpenOwner: { openedOwner += 1 },
            canExport: true, onExport: { exported += 1 },
            sleepTimerOption: .minutes(15), sleepTimerBadge: "15:00",
            onSelectSleepTimer: { _ in },
            deleteAfterWatching: false, onToggleDeleteAfterWatching: { toggledDelete += 1 },
            canDeleteLocal: true, onDeleteLocal: {},
            playlistQueue: queue(1),
            otherDownloads: [other],
            onSelectOtherDownload: { selectedOther.append($0) },
            onPlayAllDownloads: { playedAll += 1 }
        )
        page.update(data)
        page.view.layoutIfNeeded()
        #expect(!page.exportButton.isHidden && page.exportButton.isEnabled)
        #expect(!page.sleepTimerButton.isHidden && page.sleepTimerButton.menu != nil)
        #expect(!page.deleteAfterButton.isHidden)
        #expect(!page.deleteLocalButton.isHidden && page.deleteLocalButton.isEnabled)
        #expect(page.tableView.numberOfRows(inSection: 0) == 1)
        #expect(!page.isSpecCardExpanded)
        page.toggleDetailsExpanded(animated: false)
        page.view.layoutIfNeeded()
        #expect(page.isSpecCardExpanded)

        page.exportButton.sendActions(for: .touchUpInside)
        page.deleteAfterButton.sendActions(for: .touchUpInside)
        page.playAllButton.sendActions(for: .touchUpInside)
        page.tableView(page.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        #expect(exported == 1 && toggledDelete == 1 && playedAll == 1 && selectedOther == ["other-1"])
        #expect(openedOwner == 0)

        data.playlistQueue = queue(3)
        page.update(data)
        let orderActions = try #require(page.orderMenuButton.menu?.children as? [UIAction])
        #expect(orderActions.count == OfflinePlaylistOrderOption.allCases.count)
        page.tearDown()
    }

    @Test(arguments: [320, 390])
    func detailLayout(width: Int) throws {
        let page = OfflineMetadataController()
        let window = try mountOfflineTestPage(page, size: CGSize(width: width, height: 550))
        defer { page.tearDown(); window.isHidden = true }
        page.view.overrideUserInterfaceStyle = .dark
        page.view.backgroundColor = .black
        page.tableView.contentInsetAdjustmentBehavior = .never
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
            canDeleteLocal: true, onDeleteLocal: {}, otherDownloads: videos, onPlayAllDownloads: {})
        for mode in ["Discovery", "Queue"] {
            if mode == "Queue" { data.playlistQueue = queue(3) }
            page.update(data)
            page.view.layoutIfNeeded()
            let header = try #require(page.tableView.tableHeaderView)
            header.layoutIfNeeded()
            if mode == "Queue" {
                let order = page.orderMenuButton.convert(page.orderMenuButton.bounds, to: header)
                let edit = page.edit.convert(page.edit.bounds, to: header)
                #expect(header.bounds.contains(order) && header.bounds.contains(edit))
                #expect(!order.isEmpty && !edit.isEmpty && !order.intersects(edit))
            }
            let originalFrame = page.originalButton.convert(page.originalButton.bounds, to: header)
            #expect(header.bounds.contains(originalFrame))
            #expect(originalFrame.height >= 44 && originalFrame.width >= 44)
            for button in [page.exportButton, page.sleepTimerButton, page.deleteAfterButton, page.deleteLocalButton] {
                let frame = button.bounds
                #expect(frame.height >= 44 && frame.width >= 44)
            }
            installOfflineSampleCovers(in: page.view, offset: 1)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: page.view.bounds, format: format).pngData {
                page.view.layer.render(in: $0.cgContext)
            }
            Attachment.record(image, named: "Offline-\(mode)-\(width).png")
        }
    }
}
