import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native local filter settings")
struct LocalFilterPageTests {
	@MainActor
	private struct Fixture {
		let directory: URL
		let suite: String
		let defaults: UserDefaults
		let store: LocalContentFilterStore
		let undo = ContentFilterUndoToastCenter()

		init() throws {
			let id = UUID().uuidString
			directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
			let name = "SwiftPili.LocalFilterPageTests.\(id)"
			suite = name
			let isolated = try #require(UserDefaults(suiteName: name))
			defaults = isolated
			store = LocalContentFilterStore(storageURL: directory.appendingPathComponent("rules.json"),
											userDefaults: isolated, observesCloudBlocklist: false)
		}

		func cleanUp() {
			undo.dismiss()
			defaults.removePersistentDomain(forName: suite)
			try? FileManager.default.removeItem(at: directory)
		}
	}

	private func cell(_ page: LocalFilterPageController, _ section: Int, _ row: Int) -> UITableViewCell {
		page.tableView(page.tableView, cellForRowAt: IndexPath(row: row, section: section))
	}

	private func source(_ mid: String) -> LocalFilterPageCloud.Source {
		.init(mid: mid, identityRevision: 1, sessionGeneration: UUID())
	}

	@Test("Settings use the live rule counts and retired switches cannot mutate preferences")
	func settings() throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		let page = LocalFilterPageSettings(store: env.store, undoCenter: env.undo)
		page.loadViewIfNeeded()
		#expect(page.tableView.numberOfSections == 4)
		#expect(!cell(page, 3, 2).isUserInteractionEnabled)
		let toggle = try #require(cell(page, 0, 0).accessoryView as? UISwitch)
		toggle.isOn = false
		toggle.sendActions(for: .valueChanged)
		#expect(!env.store.isEnabled && !env.store.collapseFilteredComments)
		let rule = try #require(env.store.addTitleKeyword("x"))
		env.store.toggleTitleKeyword(id: rule.id, isEnabled: false)
		env.store.addCommentKeyword("y")
		#expect(page.count(for: .title) == "0/1" && page.count(for: .comment) == "1/1")
		#expect(cell(page, 3, 2).isUserInteractionEnabled)
		var routes: [LocalFilterPageRoute] = []
		page.open = { routes.append($0) }
		for row in 0..<4 { page.tableView(page.tableView, didSelectRowAt: IndexPath(row: row, section: 1)) }
		page.tableView(page.tableView, didSelectRowAt: IndexPath(row: 0, section: 2))
		#expect(routes == [.ups, .videos, .title, .comment, .cloud])
		page.tearDown()
		toggle.isOn = true
		toggle.sendActions(for: .valueChanged)
		#expect(!env.store.isEnabled)
	}

	@Test("Clear requires the confirmed rules; undo merges without resetting switches or session dislikes")
	func clearAndUndo() throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		let store = env.store
		let page = LocalFilterPageSettings(store: store, undoCenter: env.undo)
		store.blockUP(mid: 7, name: "UP")
		store.blockVideo(aid: 5, bvid: nil, title: "Title")
		store.markSessionDisliked(aid: 99, bvid: nil)
		let stale = store.makeBackup()
		let keyword = try #require(store.addTitleKeyword("a.+", isRegex: true))
		store.toggleTitleKeyword(id: keyword.id, isEnabled: false)
		page.clearConfirmed(stale)
		#expect(store.totalRuleCount == 3 && env.undo.currentToast == nil)
		page.clearConfirmed(store.makeBackup())
		#expect(store.totalRuleCount == 0 && store.isSessionDisliked(aid: 99, bvid: nil))
		store.isEnabled = false
		store.addCommentKeyword("new")
		env.undo.performUndo()
		#expect(store.totalRuleCount == 4 && !store.isEnabled)
		#expect(store.titleKeywords.first?.id == keyword.id && store.titleKeywords.first?.isEnabled == false)
		#expect(store.blockedUPs.first?.mid == 7 && store.blockedVideos.first?.aid == 5)
	}

	@Test("JSON import is additive and idempotent and rejects a corrupt file without changing the store")
	func importFile() throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		let page = LocalFilterPageSettings(store: env.store, undoCenter: env.undo)
		env.store.addTitleKeyword("old")
		let file = env.directory.appendingPathComponent("backup.json")
		try env.store.exportJSONData().write(to: file)
		env.store.clearAllRules()
		env.store.collapseFilteredComments = true
		env.store.addCommentKeyword("keep")
		#expect(try page.importFile(file).totalAdded == 1)
		#expect(try page.importFile(file).totalAdded == 0)
		#expect(env.store.collapseFilteredComments && env.store.totalRuleCount == 2)
		try Data("bad".utf8).write(to: file)
		#expect(throws: (any Error).self) { try page.importFile(file) }
		#expect(env.store.totalRuleCount == 2 && env.store.commentKeywords.first?.pattern == "keep")
	}

	@Test("Manual UP validation, row navigation and removal stay bound to the displayed entry")
	func blockedEntries() throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		let page = LocalFilterPageRules(route: .ups, store: env.store, undoCenter: env.undo)
		page.loadViewIfNeeded()
		#expect(page.tableView.tableHeaderView is UIContentUnavailableView)
		for id in ["0", "-1", "abc"] { page.addUP(uid: id, name: "x") }
		#expect(page.entries.isEmpty)
		page.addUP(uid: " 42 ", name: "")
		#expect(env.store.blockedUPs.first?.name == "UID 42")
		let original = try #require(page.entries.first)
		let oldCell = try #require(cell(page, 0, 0) as? LocalFilterPageCell)
		page.addUP(uid: "75", name: "new")
		var opened: Int?
		page.openUP = { opened = $0 }
		page.tableView(page.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
		#expect(opened == 75)
		withExtendedLifetime(oldCell) { oldCell.action.sendActions(for: .touchUpInside) }
		#expect(env.store.blockedUPs.map(\.mid) == [75])
		#expect(!page.remove(original))
		env.undo.performUndo()
		#expect(page.entries.contains(original))
		let videos = LocalFilterPageRules(route: .videos, store: env.store, undoCenter: env.undo)
		videos.loadViewIfNeeded()
		env.store.blockVideo(aid: 55, bvid: nil, title: "test", ownerName: "owner")
		var video: VideoRouteTarget?
		videos.openVideo = { video = $0 }
		let path = IndexPath(row: 0, section: 0)
		videos.tableView(videos.tableView, didSelectRowAt: path)
		#expect(video?.videoID == .aid(55))
		#expect(videos.tableView(videos.tableView, trailingSwipeActionsConfigurationForRowAt: path) != nil)
		let entry = try #require(videos.entries.first)
		#expect(videos.remove(entry))
		#expect(videos.entries.isEmpty && videos.tableView.tableHeaderView != nil)
		env.undo.performUndo()
		#expect(videos.entries == [entry])
	}

	@Test("Inline validation keeps the field, targets the correct list, and preserves disabled regex rules on undo")
	func keywordEditor() throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		env.store.addCommentKeyword("existing")
		let page = LocalFilterPageRules(route: .comment, store: env.store, undoCenter: env.undo)
		page.loadViewIfNeeded()
		#expect(page.tableView.numberOfRows(inSection: 1) == 1)
		let input = cell(page, 0, 0)
		let regex = try #require(cell(page, 0, 1).accessoryView as? UISwitch)
		regex.isOn = true
		regex.sendActions(for: .valueChanged)
		page.field.text = "["
		page.field.sendActions(for: .editingChanged)
		#expect(!page.add.isEnabled && page.validationError != nil)
		#expect(page.tableView.numberOfRows(inSection: 0) == 3)
		_ = page.textFieldShouldReturn(page.field)
		#expect(page.entries.count == 1)
		env.store.addTitleKeyword("unrelated")
		#expect(cell(page, 0, 0) === input && page.field.text == "[")
		page.field.text = "  a.+  "
		page.field.sendActions(for: .editingChanged)
		#expect(page.add.isEnabled && page.tableView.numberOfRows(inSection: 0) == 2)
		page.add.sendActions(for: .touchUpInside)
		#expect(page.field.text == "" && page.regex && !page.add.isEnabled)
		let rule = try #require(env.store.commentKeywords.first)
		#expect(rule.pattern == "a.+" && rule.isRegex && env.store.titleKeywords.count == 1)
		let control = try #require(cell(page, 1, 0).accessoryView as? UISwitch)
		control.isOn = false
		control.sendActions(for: .valueChanged)
		let disabled = try #require(page.entries.first)
		#expect(page.remove(disabled))
		env.undo.performUndo()
		#expect(env.store.commentKeywords.contains { $0.id == rule.id && !$0.isEnabled })
	}

	@Test("Cloud import distinguishes both destinations, excludes user hashes and ignores stale actions")
	func cloudImport() async throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		var account: LocalFilterPageCloud.Source? = source("1")
		let keyword = CloudDanmakuFilterRule(id: 1, type: 0, filter: "word")
		let regex = CloudDanmakuFilterRule(id: 2, type: 1, filter: "x.*")
		let hash = CloudDanmakuFilterRule(id: 3, type: 2, filter: "hash")
		let page = LocalFilterPageCloud(store: env.store, currentSource: { account }, fetch: { [keyword, regex, hash] })
		page.loadViewIfNeeded()
		page.viewWillAppear(false)
		defer { page.tearDown() }
		await page.task?.value
		#expect(page.rules.count == 3 && page.target == .both)
		let stale = try #require(cell(page, 1, 0) as? LocalFilterPageCell)
		let menu = try #require(cell(page, 0, 0) as? SettingsHubMenuCell)
		let button = try #require(menu.contentView.subviews.compactMap { $0 as? UIButton }.first)
		let items = try #require(button.menu?.children.compactMap { $0 as? UIAction })
		#expect(items.filter { $0.state == .on }.map(\.title) == [String(localized: "Both")])
		let comment = try #require(items.first { $0.title == LocalFilterPageRoute.comment.title })
		let presentation = try #require(menu.menuPresentationChanged)
		let id = ObjectIdentifier(button)
		presentation(id, true)
		button.sendAction(comment)
		#expect(page.target == .comment && button.accessibilityValue == LocalFilterPageRoute.comment.title)
		presentation(id, false)
		withExtendedLifetime(stale) { stale.action.sendActions(for: .touchUpInside) }
		#expect(env.store.totalRuleCount == 0)
		#expect(page.importRules(single: keyword) == 1)
		#expect(page.importRules(single: hash) == 0)
		#expect(env.store.titleKeywords.isEmpty)
		page.selectTarget(.both)
		#expect(page.importRules() == 3 && page.importRules() == 0)
		#expect(env.store.titleKeywords.count == 2 && env.store.commentKeywords.count == 2)
		env.store.clearAllRules()
		let old = try #require(cell(page, 1, 0) as? LocalFilterPageCell)
		account = source("1")
		withExtendedLifetime(menu) { button.sendAction(comment) }
		#expect(page.target == .both)
		withExtendedLifetime(old) { old.action.sendActions(for: .touchUpInside) }
		#expect(page.importRules() == 0 && env.store.totalRuleCount == 0)
		account = nil
		page.syncAccount()
		#expect(page.rules.isEmpty && page.task == nil && page.tableView.tableHeaderView != nil)
	}

	@Test("Cloud refresh keeps the target menu attached until it finishes closing")
	func cloudRefreshWithOpenMenu() async throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		let account = source("1")
		var response = [CloudDanmakuFilterRule(id: 1, type: 0, filter: "word")]
		let page = LocalFilterPageCloud(store: env.store, currentSource: { account }, fetch: { response })
		page.loadViewIfNeeded()
		page.viewWillAppear(false)
		defer { page.tearDown() }
		await page.task?.value
		let table = try #require(page.tableView)
		table.frame = CGRect(x: 0, y: 0, width: 360, height: 620)
		table.layoutIfNeeded()
		let path = IndexPath(row: 0, section: 0)
		let row = try #require(table.cellForRow(at: path) as? SettingsHubMenuCell)
		let button = try #require(row.contentView.hitTest(CGPoint(x: 12, y: 18), with: nil) as? UIButton)
		#expect(button.frame.midX > row.contentView.bounds.midX)
		let changed = try #require(row.menuPresentationChanged)
		changed(ObjectIdentifier(button), true)
		response = []
		page.refresh()
		await page.task?.value
		#expect(page.rules.isEmpty && table.numberOfRows(inSection: 1) == 1)
		#expect(table.cellForRow(at: path) === row)
		let action = try #require(button.menu?.children.first as? UIAction)
		button.sendAction(action)
		#expect(page.target == .both)
		changed(ObjectIdentifier(button), false)
		#expect(table.numberOfSections == 0)
	}

	@Test("A response arriving after account replacement cannot publish or finish a different request")
	func lateResponse() async throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		var account = source("1")
		var pending: CheckedContinuation<[CloudDanmakuFilterRule], Never>?
		var calls = 0
		let next = CloudDanmakuFilterRule(id: 2, type: 0, filter: "new")
		let page = LocalFilterPageCloud(store: env.store, currentSource: { account }, fetch: {
			calls += 1
			if calls == 1 { return await withCheckedContinuation { pending = $0 } }
			return [next]
		})
		page.loadViewIfNeeded()
		page.viewWillAppear(false)
		defer { page.tearDown() }
		let old = try #require(page.task)
		for _ in 0..<100 where pending == nil { await Task.yield() }
		let release = try #require(pending)
		account = source("2")
		page.syncAccount()
		await page.task?.value
		release.resume(returning: [.init(id: 1, type: 0, filter: "old")])
		await old.value
		#expect(page.rules == [next] && calls == 2)
		#expect(page.importRules() == 2 && env.store.titleKeywords.first?.pattern == "new")
	}

	@Test("Sign-in, retry, refresh failure and teardown preserve the appropriate cloud state")
	func cloudRetry() async throws {
		let env = try Fixture()
		defer { env.cleanUp() }
		var account: LocalFilterPageCloud.Source?
		var calls = 0
		let page = LocalFilterPageCloud(store: env.store, currentSource: { account }, fetch: {
			calls += 1
			guard calls == 2 else { throw URLError(.timedOut) }
			return [.init(id: 1, type: 0, filter: "word")]
		})
		page.loadViewIfNeeded()
		page.viewWillAppear(false)
		#expect(page.task == nil && calls == 0)
		account = source("1")
		page.syncAccount()
		await page.task?.value
		let header = try #require(page.tableView.tableHeaderView as? UIContentUnavailableView)
		let config: any UIContentConfiguration = header.configuration
		let retry = try #require((config as? UIContentUnavailableConfiguration)?.buttonProperties.primaryAction)
		UIButton().sendAction(retry)
		UIButton().sendAction(retry)
		await page.task?.value
		#expect(page.rules.count == 1 && calls == 2 && page.tableView.tableHeaderView == nil)
		page.refresh()
		await page.task?.value
		#expect(page.rules.count == 1 && calls == 3)
		page.tearDown()
		UIButton().sendAction(retry)
		#expect(page.task == nil && page.importRules() == 0 && calls == 3)
	}
}
