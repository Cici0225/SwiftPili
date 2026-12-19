import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Settings hub page")
struct SettingsHubPageTests {
    private func top<Page: UIViewController>(_ type: Page.Type, in nav: UINavigationController) throws -> Page {
        let owner = try #require(nav.topViewController)
        owner.loadViewIfNeeded()
        return try #require(owner.children.first as? Page)
    }

    @Test func quickQualityUsesEnclosingStackAndRetiresOnlyPoppedPages() throws {
        let hub = SettingsHubPageController(style: .insetGrouped)
        defer { hub.tearDown() }
        let owner = UIViewController()
        owner.addChild(hub)
        owner.view.addSubview(hub.view)
        hub.didMove(toParent: owner)
        let nav = UINavigationController(rootViewController: owner)
        nav.loadViewIfNeeded()
        let quality = IndexPath(row: 1, section: 0)
        hub.tableView(hub.tableView, didSelectRowAt: quality)
        let category = try top(SettingsCategoryController.self, in: nav)
        #expect(category.screen == .quickQuality)
        let host = try #require(category.parent)
        for width: CGFloat in [358, 924, 320] {
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 640)
            host.view.layoutIfNeeded()
            let safe = host.view.safeAreaLayoutGuide.layoutFrame
            #expect(category.view.frame.midX == safe.midX)
            #expect(category.view.frame.width == min(safe.width, ReadableWidth.form))
        }
        let open = try #require(category.onOpen)
        category.tableView(category.tableView, didSelectRowAt: .init(row: 0, section: 0))
        let picker = try top(SettingsCategoryController.self, in: nav)
        #expect(picker.screen == .picker(.wifi))
        #expect(picker.onOpen == nil)
        open(.quality(.cellular))
        hub.tableView(hub.tableView, didSelectRowAt: quality)
        #expect(nav.viewControllers.count == 3)
        nav.popViewController(animated: false)
        #expect(picker.sections.isEmpty)
        #expect(category.onOpen != nil && !category.sections.isEmpty)
        nav.popViewController(animated: false)
        #expect(category.onOpen == nil)
        open(.quality(.cellular))
        #expect(nav.topViewController === owner)
    }

    @Test func nestedFiltersUseCurrentEnvironmentAndRejectRetiredActions() throws {
        let hub = SettingsHubPageController(style: .insetGrouped)
        let nav = UINavigationController(rootViewController: hub)
        nav.loadViewIfNeeded()
        hub.loadViewIfNeeded()
        defer { hub.tearDown() }
        var users: [Int] = []
        var videos: [VideoRouteTarget] = []
        hub.updateRoutes(openUser: { _ in Issue.record("Stale environment") }, openVideo: { _ in },
                         openLink: { _ in }, accounts: .shared, auth: .shared)
        let index = try #require(SettingsCategory.allCases.firstIndex(of: .communityPrivacy))
        hub.tableView(hub.tableView, didSelectRowAt: .init(row: index, section: 1))
        let category = try top(SettingsCategoryController.self, in: nav)
        #expect(category.screen == .category(.communityPrivacy))
        category.onOpen?(.localFilter)
        let filter = try top(LocalFilterPageSettings.self, in: nav)
        let open = try #require(filter.open)
        open(.ups)
        let rules = try top(LocalFilterPageRules.self, in: nav)
        #expect(nav.topViewController?.navigationItem.rightBarButtonItem != nil)
        let user = try #require(rules.openUP)
        hub.updateRoutes(openUser: { users.append($0) }, openVideo: { videos.append($0) },
                         openLink: { _ in }, accounts: .shared, auth: .shared)
        user(7)
        open(.videos)
        #expect(nav.viewControllers.count == 4)
        nav.popViewController(animated: false)
        user(8)
        #expect(users == [7] && rules.retired)
        open(.videos)
        let videoRules = try top(LocalFilterPageRules.self, in: nav)
        let video = try #require(videoRules.openVideo)
        let target = VideoRouteTarget(videoID: .aid(42))
        video(target)
        hub.tearDown()
        video(target)
        #expect(videos == [target])
        #expect(filter.retired && videoRules.retired && category.onOpen == nil)
    }

    @Test func retiredExperimentSwitchRejectsLateActions() throws {
        let page = ExperimentalSettingsPageController(style: .insetGrouped)
        page.loadViewIfNeeded()
        let cell = page.tableView(page.tableView, cellForRowAt: .init(row: 0, section: 0))
        let toggle = try #require(cell.accessoryView as? UISwitch)
        let original = toggle.isOn
        page.tearDown()
        toggle.isOn = !original
        toggle.sendActions(for: .valueChanged)
        #expect(toggle.isOn == original)
        #expect(ExperimentalSettingsStore.shared.snapshot.masterEnabled == original)
    }

    @Test("The hub restores quick actions and canonical categories after searching")
    func sections() {
        var state = SettingsHubPageState()
        state.search("  HTTP/2 \n")
        #expect(state.query == "HTTP/2")
        #expect(state.sections.flatMap(\.rows).contains { $0.destination == .category(.diagnosticsAbout) })
        state.search("no-match-for-settings-hub-1234567")
        #expect(state.sections.isEmpty)
        state.search(" \n")
        #expect(state.sections.map(\.rows) == [
            [.appearance, .quality, .clearCache],
            SettingsCategory.allCases.map(SettingsHubPageState.Row.category),
        ])
    }

    @Test("Quick actions stay local except for the existing quality destination")
    func quickRoutes() {
        typealias Row = SettingsHubPageState.Row
        #expect(Row.appearance.destination == nil)
        #expect(Row.clearCache.destination == nil)
        #expect(Row.quality.destination == .quality)
        for category in SettingsCategory.allCases {
            #expect(Row.category(category).destination == .category(category))
        }
    }

    @Test("Search keeps catalog ordering and routes every match to the correct category")
    func searchRoutes() {
        var state = SettingsHubPageState()
        for query in ["wifi quality", "AI 评论", "海报", "HTTP/2", "缓存", "震动", "弹幕"] {
            state.search(query)
            let rows = state.sections.flatMap(\.rows)
            let matches = SettingsSearchCatalog.search(query)
            #expect(!matches.isEmpty)
            #expect(rows == matches.map(SettingsHubPageState.Row.result))
            #expect(rows.compactMap(\.destination) == matches.map { .category($0.category) })
        }
    }

    @Test("Wi-Fi and cellular use player labels with numeric fallback for unknown IDs")
    func qualitySummary() throws {
        let label = try #require(PlayerViewModel.qualityMap[116])
        let summary = SettingsHubSummary.qualitySummary(wifi: 116, cellular: 99999)
        #expect(summary == "Wi-Fi \(label) / \(String(localized: "Cellular")) 99999")
    }

    @Test("The probe retains its grant when disabled and storage errors lock all edits")
    func experimentGates() {
        var snapshot = ExperimentalSettingsSnapshot()
        snapshot.grants[.http2Probe] = true
        let disabled = SettingsHubExperimentState(snapshot: snapshot, storageError: nil)
        #expect(disabled.canEdit)
        #expect(disabled.probeGranted)
        #expect(!disabled.canEditProbe)
        snapshot.masterEnabled = true
        let enabled = SettingsHubExperimentState(snapshot: snapshot, storageError: nil)
        #expect(enabled.canEditProbe)
        let failed = SettingsHubExperimentState(snapshot: snapshot, storageError: "read-only")
        #expect(!failed.canEdit)
        #expect(!failed.canEditProbe)
        #expect(failed.probeGranted)
        #if DEBUG
        #expect(disabled.canEditEngine == disabled.snapshot.isAllowed(.diagnostics))
        #expect(!failed.canEditEngine)
        #endif
    }

    @Test("UIKit search drives results, selection, empty feedback and cancel")
    func searchInteraction() throws {
        let controller = SettingsHubPageController(style: .insetGrouped).searchable(placeholder: "Search")
        let nav = UINavigationController(rootViewController: controller)
        controller.loadViewIfNeeded()
        defer { controller.tearDown() }
        let table = try #require(controller.tableView)
        let bar = try #require(table.tableHeaderView as? UISearchBar)
        #expect(bar.placeholder == "Search")
        controller.searchBar(bar, textDidChange: "wifi quality")
        #expect(table.numberOfSections == 1)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 0))
        #expect(nav.viewControllers.count == 2)
        #expect(nav.topViewController?.title == SettingsCategory.playbackBehavior.localizedTitle)
        _ = nav.popViewController(animated: false)
        controller.searchBar(bar, textDidChange: "nonexistent_settings_token_xyz")
        #expect(table.numberOfSections == 0)
        #expect(table.backgroundView is UIContentUnavailableView)
        controller.searchBarCancelButtonClicked(bar)
        #expect(table.backgroundView == nil)
        #expect(table.numberOfSections == 2)
        #expect(table.numberOfRows(inSection: 0) == 3)
        #expect(table.numberOfRows(inSection: 1) == SettingsCategory.allCases.count)
    }
}
