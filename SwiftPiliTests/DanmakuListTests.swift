import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Danmaku list and history", .serialized)
struct DanmakuListTests {
	private nonisolated static func elem(_ id: Int64, at progress: TimeInterval, _ content: String, mode: Int = 1,
										 hash: String = "abc") -> DanmakuElem {
		DanmakuElem(id: id, progress: progress, mode: mode, fontSize: 25, color: 0xFF_FF_FF,
					midHash: hash, content: content, idStr: String(id))
	}

	private func source(duration: TimeInterval = 1000) -> DanmakuListModel.Source {
		.init(oid: 42, duration: duration, pageSeconds: 360, offlineDirectory: nil, isOfflineOnly: false)
	}

	private func waitUntil(_ condition: () -> Bool) async {
		for _ in 0..<150 where !condition() {
			try? await Task.sleep(for: .milliseconds(20))
		}
	}

	@Test func loadsEverySegmentMergesDuplicatesAndReusesSeededSegments() async {
		let calls = FetchLog()
		let seeded = [1: [Self.elem(1, at: 5, "seeded"), Self.elem(2, at: 1, "first")]]
		let model = DanmakuListModel(source: source(), seed: seeded)
		model.fetchSegment = { _, index in
			await calls.record(index)
			return [Self.elem(Int64(index * 10), at: Double(index) * 300, "segment \(index)"), Self.elem(1, at: 5, "seeded")]
		}
		model.load()
		await waitUntil { model.phase == .ready }
		#expect(await calls.sorted == [2, 3])
		#expect(model.rows.map(\.listText) == ["first", "seeded", "segment 2", "segment 3"])
		#expect(model.totalCount == 4)

		model.query = "SEGMENT"
		#expect(model.rows.map(\.listText) == ["segment 2", "segment 3"])
		model.query = ""
		#expect(model.rowIndex(at: 0.5) == 0)
		#expect(model.rowIndex(at: 650) == 2)
		#expect(model.rowIndex(at: 5000) == 3)
	}

	@Test func allFailedSegmentsSurfaceRetryableFailure() async {
		let model = DanmakuListModel(source: source(duration: 100))
		model.fetchSegment = { _, _ in throw DanmakuListLoadError.malformed }
		model.load()
		await waitUntil { model.phase == .failed }
		#expect(model.phase == .failed)
		#expect(DanmakuListModel(source: nil).phase == .unavailable)
	}

	@Test func historySelectionSwapsRowsAndNotifiesRenderer() async {
		let model = DanmakuListModel(source: source(duration: 100))
		model.isSignedIn = { true }
		model.fetchSegment = { _, _ in [Self.elem(1, at: 1, "live")] }
		model.fetchHistory = { _, date in [Self.elem(9, at: 3, "archived \(date)")] }
		var applied: [(Int?, String?)] = []
		model.onHistoryApplied = { elements, date in applied.append((elements?.count, date)) }
		model.load()
		await waitUntil { model.phase == .ready }
		#expect(model.canBrowseHistory)

		model.selectHistory(date: "2024-05-01")
		await waitUntil { model.historyDate != nil }
		#expect(model.rows.map(\.listText) == ["archived 2024-05-01"])
		#expect(applied.last?.0 == 1 && applied.last?.1 == "2024-05-01")

		model.selectHistory(date: nil)
		#expect(model.historyDate == nil)
		#expect(model.rows.map(\.listText) == ["live"])
		#expect(applied.last?.0 == nil && applied.last?.1 == nil)

		model.isSignedIn = { false }
		#expect(!model.canBrowseHistory)
	}

	@Test func storeHistoryOverrideReplacesLiveWindow() {
		let store = DanmakuSegmentStore(isOfflineOnly: true)
		store.reset(oid: 42)
		store.applyHistory([Self.elem(1, at: 10, "a"), Self.elem(2, at: 400, "b")], date: "2024-05-01")
		#expect(store.historyDate == "2024-05-01")
		#expect(store.elements(from: 0, to: 20).map(\.content) == ["a"])
		#expect(store.elements(from: 0, to: 500).count == 2)
		#expect(store.admitCursor(from: 0, to: 30) == 30)
		store.applyHistory(nil, date: nil)
		#expect(store.historyDate == nil)
		#expect(store.elements(from: 0, to: 500).isEmpty)
		store.applyHistory([Self.elem(3, at: 1, "c")], date: "2024-06-01")
		store.reset(oid: 7)
		#expect(store.historyDate == nil)
	}

	@Test func historyDatesDecodeArraysAndNull() throws {
		let decoder = JSONDecoder()
		let dates = try decoder.decode(DanmakuHistoryDates.self, from: Data(#"["2024-01-01","2024-01-03"]"#.utf8))
		#expect(dates.dates == ["2024-01-01", "2024-01-03"])
		let empty = try decoder.decode(DanmakuHistoryDates.self, from: Data("{}".utf8))
		#expect(empty.dates.isEmpty)
	}

	@Test func advancedDanmakuListsScriptTextAndMergeDropsUnsupportedModes() {
		let script = #"[0,0,"1-1",4.5,"Hello",0,0,0,0,500,0,true,"SimHei",1]"#
		let advanced = Self.elem(5, at: 2, script, mode: 7)
		let code = Self.elem(6, at: 3, "def()", mode: 8)
		#expect(advanced.listText == DanmakuAdvancedScript.parse(script)?.text ?? script)
		#expect(DanmakuListModel.merge([code, advanced]).map(\.id) == [5])
	}

	@Test func menuPolicyAddsDanmakuListAfterSettings() {
		var context = PlayerMoreSheetContext(mode: .vod, hasDanmakuSettings: true)
		#expect(!PlayerMoreSheetPolicy.playbackItems(for: context).contains(.danmakuList))
		context.hasDanmakuList = true
		let items = PlayerMoreSheetPolicy.playbackItems(for: context)
		let settings = items.firstIndex(of: .danmakuSettings)
		#expect(settings.map { items[$0 + 1] } == .danmakuList)
		#expect(PlayerLandscapeDrawerPage.danmakuList(player: PlayerViewModel.shared).identity == .danmakuList)
	}

	@Test func listCellShowsTimeModeAndBlockedState() {
		let cell = DanmakuListCell(style: .default, reuseIdentifier: nil)
		cell.configure(Self.elem(1, at: 75, "顶部弹幕", mode: 5), overlay: false, blocked: true)
		#expect(cell.accessibilityLabel == "1:15, \(String(localized: "Top")), 顶部弹幕")
	}
}

private actor FetchLog {
	private var indices: [Int] = []
	var sorted: [Int] { indices.sorted() }

	func record(_ index: Int) {
		indices.append(index)
	}
}
