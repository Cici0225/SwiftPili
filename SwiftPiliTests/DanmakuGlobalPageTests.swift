import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native global danmaku settings")
struct DanmakuGlobalPageTests {
    private typealias Prefs = DanmakuRenderPreferences
    private typealias Rule = CloudDanmakuFilterRule
    private typealias Source = DanmakuGlobalCloud.Source

    private func account(_ mid: String = "1") -> Source {
        Source(mid: mid, identityRevision: 1, sessionGeneration: UUID())
    }

    private func isolated() throws -> (UserDefaults, String) {
        let suite = "SwiftPili.DanmakuGlobal.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: DanmakuFeatureGate.defaultsKey)
        return (defaults, suite)
    }

    private func cell(_ page: DanmakuGlobalPageController, _ section: Int, _ row: Int) -> UITableViewCell {
        page.tableView(page.tableView, cellForRowAt: IndexPath(row: row, section: section))
    }

    @Test("Master gate hides controls and rejects stale events; stepping inline preserves inherited fullscreen size")
    func display() throws {
        let (defaults, suite) = try isolated()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1.2, forKey: Prefs.fontScaleKey)
        defaults.set(0.98, forKey: Prefs.opacityKey)
        let page = DanmakuGlobalPageController(defaults: defaults, client: .init(account: { nil }))
        page.loadViewIfNeeded()
        page.viewWillAppear(false)
        defer { page.tearDown() }
        #expect(page.numberOfSections(in: page.tableView) == 5)
        #expect(page.tableView(page.tableView, numberOfRowsInSection: 1) == 8)
        #expect(page.tableView(page.tableView, numberOfRowsInSection: 4) == 1)
        let opacity = try #require(cell(page, 1, 3) as? DanmakuGlobalStepper)
        opacity.accessibilityIncrement()
        #expect(Prefs.load(defaults).opacity == 1)
        let inline = try #require(cell(page, 1, 4) as? DanmakuGlobalStepper)
        inline.accessibilityIncrement()
        #expect(abs(Prefs.load(defaults).fontScale - 1.3) < 0.0001)
        #expect(Prefs.load(defaults).fullscreenFontScale == 1.2)
        let master = try #require(cell(page, 0, 0).accessoryView as? UISwitch)
        master.isOn = false
        master.sendActions(for: .valueChanged)
        #expect(page.numberOfSections(in: page.tableView) == 1)
        opacity.accessibilityDecrement()
        #expect(Prefs.load(defaults).opacity == 1)
        page.tearDown()
        master.isOn = true
        master.sendActions(for: .valueChanged)
        #expect(!DanmakuFeatureGate.isEnabled(defaults))
    }

    @Test("Local edits use backup keys; importing merges filters without discarding the draft")
    func backup() throws {
        let (defaults, suite) = try isolated()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = LocalContentFilterStore(storageURL: directory.appendingPathComponent("rules.json"),
                                            userDefaults: defaults, observesCloudBlocklist: false)
        var pruned: [String] = []
        let page = DanmakuGlobalPageController(defaults: defaults, client: .init(account: { nil }), prune: { pruned.append($0) })
        page.loadViewIfNeeded()
        page.viewWillAppear(false)
        defer { page.tearDown() }
        page.keyword.text = "  Alpha\n"
        _ = page.textFieldShouldReturn(page.keyword)
        #expect(pruned == ["Alpha"] && page.keyword.text == "")
        page.keyword.text = "alpha"
        _ = page.textFieldShouldReturn(page.keyword)
        #expect(Prefs.load(defaults).blockedKeywords == ["Alpha"])
        Prefs.addBlockedSenderHash("ABC", in: defaults)
        let data = try AppConfigurationBackupStore.exportJSONData(defaults: defaults, contentFilterStore: store)
        let backup = try AppConfigurationBackupStore.decodeBackup(from: data)
        #expect(AppConfigurationBackupStore.preview(for: backup).danmakuRuleCount == 2)
        defaults.set(["Beta"], forKey: Prefs.blockKeywordsKey)
        Prefs.clearBlockedSenderHashes(in: defaults)
        page.keyword.text = "unfinished"
        try AppConfigurationBackupStore.importBackup(backup, mode: .mergeRulesOnly, defaults: defaults,
                                                      contentFilterStore: store, refreshLiveStores: false)
        page.syncPreferences()
        #expect(page.keyword.text == "unfinished")
        #expect(page.tableView(page.tableView, numberOfRowsInSection: 2) == 3)
        #expect(Prefs.load(defaults).blockedSenderHashes == ["abc"])
        #expect(Prefs.load(defaults).blockedKeywords == ["Beta", "Alpha"])
    }

    @Test("A replacement session with the same mid supersedes loading and revokes old actions")
    func sessionChange() async throws {
        let (defaults, suite) = try isolated()
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = account()
        var current: Source? = old
        var pending: CheckedContinuation<[Rule], Never>?
        let latest = Rule(id: 1, type: 0, filter: "current")
        let cloud = DanmakuGlobalCloud(defaults: defaults, client: .init(account: { current }, fetch: {
            if current == old { return await withCheckedContinuation { pending = $0 } }
            return [latest]
        }, delete: { _ in Issue.record("Stale delete reached the API") }))
        cloud.sync()
        let stale = try #require(cloud.loadTask)
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let release = try #require(pending)
        current = account()
        cloud.sync()
        await cloud.loadTask?.value
        release.resume(returning: [.init(id: 1, type: 0, filter: "old")])
        await stale.value
        #expect(cloud.rules == [latest])
        #expect(cloud.delete(latest, for: old) == nil)
        current = nil
        cloud.sync()
        #expect(cloud.rules.isEmpty && cloud.source == nil && cloud.loadTask == nil)
    }

    @Test("Failed refresh keeps rows; overlapping deletes restore only the failed ID in place")
    func rollback() async throws {
        let (defaults, suite) = try isolated()
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = account()
        let rows = [Rule(id: 1, type: 1, filter: "abc"), Rule(id: 2, type: 2, filter: "hash"),
                    Rule(id: 0, type: 5, filter: "legacy")]
        var fetchCount = 0
        var pending: CheckedContinuation<Void, Never>?
        let cloud = DanmakuGlobalCloud(defaults: defaults, client: .init(account: { source }, fetch: {
            fetchCount += 1
            if fetchCount > 1 { throw URLError(.timedOut) }
            return rows
        }, delete: { id in
            if id == 1 {
                await withCheckedContinuation { pending = $0 }
                throw URLError(.cannotConnectToHost)
            }
        }))
        cloud.sync()
        await cloud.loadTask?.value
        #expect(fetchCount == 1)
        cloud.refresh()
        await cloud.loadTask?.value
        #expect(cloud.failure != nil && cloud.rules == rows)
        #expect(cloud.delete(rows[2], for: source) == nil)
        let first = try #require(cloud.delete(rows[0], for: source))
        #expect(cloud.delete(rows[0], for: source) == nil)
        let second = try #require(cloud.delete(rows[1], for: source))
        #expect(cloud.rules == [rows[2]])
        await second.value
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let resume = try #require(pending)
        resume.resume()
        await first.value
        #expect(cloud.rules == [rows[0], rows[2]])
    }

    @Test("Editor revalidates kind and duplicate rules, locks submission, retries and only mirrors keywords")
    func editor() async throws {
        let (defaults, suite) = try isolated()
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = account()
        var calls: [String] = []
        var closed = 0
        var pruned: [String] = []
        let client = DanmakuGlobalCloud.Client(account: { source }, fetch: { [.init(id: 1, type: 0, filter: "Hello")] },
            add: { _, value in
                calls.append(value)
                if calls.count == 1 { throw URLError(.timedOut) }
            })
        let page = DanmakuGlobalPageController(defaults: defaults, client: client, prune: { pruned.append($0) })
        page.loadViewIfNeeded()
        page.viewWillAppear(false)
        defer { page.tearDown() }
        await page.cloud.loadTask?.value
        let editor = DanmakuGlobalRuleEditor(cloud: page.cloud, account: source) { closed += 1 }
        editor.loadViewIfNeeded()
        editor.field.text = " HELLO "
        editor.submit()
        #expect(editor.task == nil)
        editor.kindControl.selectedSegmentIndex = 1
        editor.field.text = "["
        editor.submit()
        #expect(editor.task == nil)
        editor.field.text = " ^hello "
        editor.submit()
        editor.submit()
        await editor.task?.value
        #expect(calls == ["^hello"] && closed == 0 && editor.field.isEnabled)
        editor.submit()
        await editor.task?.value
        await page.cloud.loadTask?.value
        #expect(closed == 1 && pruned.isEmpty && Prefs.load(defaults).blockedKeywords.isEmpty)
        let keyword = DanmakuGlobalRuleEditor(cloud: page.cloud, account: source) { closed += 1 }
        keyword.loadViewIfNeeded()
        keyword.field.text = "  world  "
        keyword.submit()
        await keyword.task?.value
        await page.cloud.loadTask?.value
        #expect(closed == 2 && pruned == ["world"] && Prefs.load(defaults).blockedKeywords == ["world"])
    }

    @Test("A successful response after sign-out cannot prune or publish to the next session")
    func lateAdd() async throws {
        let (defaults, suite) = try isolated()
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = account()
        var current: Source? = source
        var pending: CheckedContinuation<Void, Never>?
        let cloud = DanmakuGlobalCloud(defaults: defaults, client: .init(account: { current }, fetch: { [] }, add: { _, _ in
            await withCheckedContinuation { pending = $0 }
        }))
        cloud.didAdd = { _, _ in Issue.record("Retired account published a keyword") }
        cloud.sync()
        await cloud.loadTask?.value
        let editor = DanmakuGlobalRuleEditor(cloud: cloud, account: source) { Issue.record("Retired editor closed a sheet") }
        editor.loadViewIfNeeded()
        editor.field.text = "old"
        editor.submit()
        let old = try #require(editor.task)
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let resume = try #require(pending)
        current = nil
        cloud.sync()
        resume.resume()
        await old.value
        #expect(cloud.source == nil && cloud.rules.isEmpty)
    }
}
