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
        page.setEditing(true, animated: false)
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
}
