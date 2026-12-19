import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("CDN settings page")
struct CDNSettingsPageTests {
    @Test("Imported priorities retain the first known entry and fill in every missing provider exactly once")
    func importedPriority() {
        let order = CDNProvider.normalizedPriority(["huawei", "unknown", "tencent", "huawei", "tencent"])
        #expect(order == [.huawei, .tencent, .alibaba, .baidu, .other, .overseas])
        #expect(CDNProvider.normalizedPriority([]) == CDNProvider.defaultPriority)
    }

    @Test("Manual probes cover both defaults then each provider's primary node")
    func services() {
        let expected: [CDNService] = [.baseUrl, .backupUrl] + CDNProvider.allCases.map(\.primaryService)
        #expect(CDNSettingsPageState.services == expected)
    }

    @Test("Budget stays within the slider range in half-megabyte steps")
    func budget() {
        #expect(CDNSettingsPageState.roundedBudget(0) == 0.5)
        #expect(CDNSettingsPageState.roundedBudget(1.24) == 1)
        #expect(CDNSettingsPageState.roundedBudget(1.25) == 1.5)
        #expect(CDNSettingsPageState.roundedBudget(9) == 8)
    }

    @Test("The selected secondary node checks its provider; tapping that provider saves its primary")
    func selectionAndNavigation() throws {
        let store = OfflineCDNStore()
        store.selected = .alib
        let state = CDNSettingsPageState(store: store)
        let controller = CDNSettingsPageController(state: state)
        controller.loadViewIfNeeded()
        let table = try #require(controller.tableView)
        var opens = 0
        controller.onOpenPriority = { opens += 1 }
        let priority = IndexPath(row: 0, section: 1)
        controller.tableView(table, didSelectRowAt: priority)
        #expect(opens == 1)
        let manual = table.numberOfSections - 1
        let provider = IndexPath(row: 4, section: manual)
        let cell = controller.tableView(table, cellForRowAt: provider)
        #expect(cell.accessibilityTraits.contains(.selected))
        #expect(store.selected == .alib)
        controller.tableView(table, didSelectRowAt: provider)
        #expect(store.selected == .ali)
        controller.tableView(table, didSelectRowAt: IndexPath(row: 2, section: manual))
        #expect(store.selected == .baseUrl)
        #expect(!state.isSelected(.backupUrl))
        #expect(!state.isSelected(.ali))
        controller.tearDown()
        controller.tableView(table, didSelectRowAt: priority)
        #expect(opens == 1)
        #expect(controller.onOpenPriority == nil)
    }

    @Test("UIKit switches change the manual section, respect storage errors and persist budget steps")
    func controls() throws {
        let store = OfflineCDNStore()
        store.canEditHTTP2 = false
        let controller = CDNSettingsPageController(state: CDNSettingsPageState(store: store))
        controller.loadViewIfNeeded()
        defer { controller.tearDown() }
        let table = try #require(controller.tableView)
        func cell(_ section: Int, _ row: Int) -> UITableViewCell {
            controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
        }
        #expect(table.numberOfSections == 5)
        #expect(controller.tableView(table, titleForHeaderInSection: 4) == String(localized: "Manual CDN Selection"))
        let smart = try #require(cell(0, 0).accessoryView as? UISwitch)
        smart.isOn = true
        smart.sendActions(for: .valueChanged)
        #expect(store.isOn(.smart))
        #expect(table.numberOfSections == 6)
        #expect(controller.tableView(table, titleForHeaderInSection: 5) == String(localized: "Manual CDN Fallback"))
        let locked = try #require(cell(2, 3).accessoryView as? UISwitch)
        #expect(!locked.isEnabled)
        locked.isOn = true
        locked.sendActions(for: .valueChanged)
        #expect(!store.isOn(.http2))
        let budget = cell(2, 1)
        let stack = try #require(budget.contentView.subviews.compactMap { $0 as? UIStackView }.first)
        let slider = try #require(stack.arrangedSubviews.last as? UISlider)
        slider.value = 3.26
        slider.sendActions(for: .valueChanged)
        #expect(slider.value == 3.5)
        #expect(store.budget == 3.5)
        let toggles: [(Int, Int, CDNSettingsToggle)] = [(2, 2, .cellular), (3, 0, .fallback), (4, 0, .blockPCDN)]
        for (section, row, toggle) in toggles {
            let control = try #require(cell(section, row).accessoryView as? UISwitch)
            control.isOn = true
            control.sendActions(for: .valueChanged)
            #expect(store.isOn(toggle))
        }
        controller.tearDown()
        slider.value = 6
        slider.sendActions(for: .valueChanged)
        #expect(store.budget == 3.5)
    }

    @Test("Automatic status hides the empty hint during a sweep and detects a private client IP")
    func status() {
        let store = OfflineCDNStore()
        store.set(.smart, enabled: true)
        let state = CDNSettingsPageState(store: store)
        store.status.client = .init(ip: "192.168.1.2", isp: "", province: "Local", country: "")
        let rows = state.sections[1].rows
        guard rows.count == 4, case .message(.network("192.168.1.2 / Local")) = rows[0],
              case .message(.warning) = rows[1], case .message(.noNode) = rows[2], case .retest = rows[3] else {
            Issue.record("Missing network status, warning or retest action")
            return
        }
        store.status.isTesting = true
        #expect(state.sections[1].rows.count == 3)
        store.status.best = .init(service: .cos, host: "offline.invalid", ip: "192.168.1.1", isp: "Test",
                                  province: "Local", latencyMs: 42, sameISP: true, sameProvince: true)
        guard case .best(let best) = state.sections[1].rows[2] else {
            Issue.record("A previous result should stay visible while re-testing")
            return
        }
        #expect(best.service == .cos)
        let cell = CDNSettingsCells.node(best)
        let labels = descendants(of: cell.contentView, type: UILabel.self).compactMap(\.text)
        #expect(labels.contains(String(localized: "Same ISP")))
        #expect(labels.contains(String(localized: "Same Province")))
        let address = descendants(of: cell.contentView, type: UITextView.self).first
        #expect(address?.isSelectable == true)
        #expect(address?.text == "IP: 192.168.1.1 / Test / Local")
    }

    @Test("Speed badges retain the result text and threshold colors")
    func speedBadges() throws {
        let cases: [(CDNTestResult, UIColor)] = [
            (.init(speed: 5, error: nil), .systemGreen),
            (.init(speed: 1, error: nil), .systemOrange),
            (.init(speed: 0.5, error: nil), .systemRed),
            (.init(speed: 0, error: "offline-error"), .systemRed),
        ]
        for (result, color) in cases {
            let cell = CDNSettingsCells.service(.ali, selected: true, result: result)
            let labels = descendants(of: cell.contentView, type: UILabel.self)
            let badge = try #require(labels.first { $0.text == result.displayText })
            #expect(badge.textColor == color)
            #expect(cell.accessibilityValue == result.displayText)
        }
    }

    @Test("Manual download reuses one sample, reports partial failures and closes the measurement window")
    func speedTest() async {
        let store = OfflineCDNStore()
        let state = CDNSettingsPageState(store: store)
        var progress: [Int] = []
        await state.testAll {
            if state.isTesting { progress.append(state.results.count) }
        }
        let services = CDNSettingsPageState.services
        #expect(progress == Array(0...services.count))
        #expect(store.samples == 1)
        #expect(store.measured == services)
        #expect(store.sampleURLs == Array(repeating: "offline-sample", count: services.count))
        #expect(state.results[.backupUrl]?.error == "offline-error")
        #expect(state.results[.ali]?.speed == 6)
        #expect(!state.isTesting)
        #expect(state.testError == nil)
        #expect(store.opened.count == 1)
        #expect(store.closed == store.opened)

        store.sampleFails = true
        await state.testAll {}
        #expect(state.results.isEmpty)
        #expect(state.testError == CDNTestError.noStream.localizedDescription)
        #expect(!state.isTesting)
        #expect(store.measured == services)
        #expect(store.opened.count == 2)
        #expect(store.closed == store.opened)
        guard case .message(.error) = state.manualSection.rows[2] else {
            Issue.record("The sample error should appear above the manual choices")
            return
        }
    }

    @Test("Cancellation discards the in-flight result and balances the window")
    func cancellation() async {
        let store = OfflineCDNStore()
        let state = CDNSettingsPageState(store: store)
        let work = Task { await state.testAll {} }
        store.onMeasure = { work.cancel() }
        await work.value
        #expect(store.measured == [.baseUrl])
        #expect(store.closed == store.opened)
        #expect(state.results.isEmpty)
        #expect(!state.isTesting)
        #expect(state.testError == nil)
    }

    @Test("Moving to a final row or resetting persists before reranking; no-ops do neither")
    func priority() throws {
        var saved: [[CDNProvider]] = []
        var reranked: [[CDNProvider]] = []
        let original = CDNProvider.defaultPriority
        let priority = CDNProviderPriorityState(order: original, save: { saved.append($0) },
                                                rerank: { reranked.append(saved.last ?? []) })
        let controller = CDNProviderPriorityController(priority: priority)
        controller.loadViewIfNeeded()
        let table = try #require(controller.tableView)
        #expect(table.isEditing)
        #expect(!priority.canReset)
        let first = IndexPath(row: 0, section: 0)
        let last = IndexPath(row: original.count - 1, section: 0)
        controller.tableView(table, moveRowAt: first, to: last)
        let moved = Array(original.dropFirst()) + [original[0]]
        #expect(priority.order == moved)
        #expect(priority.canReset)
        controller.tableView(table, moveRowAt: last, to: first)
        #expect(priority.order == original)
        priority.move(from: 0, to: 0)
        priority.move(from: 0, to: original.count)
        priority.move(from: 0, to: original.count - 1)
        priority.reset()
        priority.reset()
        #expect(!priority.canReset)
        #expect(saved == [moved, original, moved, original])
        #expect(reranked == saved)
    }

    private final class PriorityWindowHost: UIViewController {
        var onFirstAppearance: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onFirstAppearance?()
            onFirstAppearance = nil
        }
    }

    @Test("A native move refreshes ranks by provider and reset restores the first provider")
    func visiblePriorityRanks() async throws {
        let original = CDNProvider.defaultPriority
        let priority = CDNProviderPriorityState(order: original, save: { _ in }, rerank: {})
        let controller = CDNProviderPriorityController(priority: priority)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive })
        let window = UIWindow(windowScene: scene)
        let host = PriorityWindowHost()
        window.rootViewController = host
        host.addChild(controller)
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
        defer {
            window.isHidden = true
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            window.rootViewController = nil
        }
        // Layout alone doesn't finish the root controller's appearance transition.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            host.onFirstAppearance = { continuation.resume() }
            window.isHidden = false
        }
        let table = try #require(controller.tableView)
        try #require(table.window === window && !window.isHidden)
        window.layoutIfNeeded()
        let first = IndexPath(row: 0, section: 0)
        let second = IndexPath(row: 1, section: 0)
        let oldLeader = try #require(table.cellForRow(at: first))
        let newLeader = try #require(table.cellForRow(at: second))
        let oldRank = try #require(descendants(of: oldLeader.contentView, type: UILabel.self).first { $0.text == "1" })
        let newRank = try #require(descendants(of: newLeader.contentView, type: UILabel.self).first { $0.text == "2" })
        controller.tableView(table, moveRowAt: first, to: second)
        #expect(oldRank.text == "2")
        #expect(oldRank.textColor == .secondaryLabel)
        #expect(newRank.text == "1")
        #expect(newRank.textColor == UIColor.biliAccent)
        #expect(controller.tableView(table, cellForRowAt: first).accessibilityLabel == newLeader.accessibilityLabel)
        priority.reset()
        let restored = controller.tableView(table, cellForRowAt: first)
        #expect(restored.accessibilityLabel == oldLeader.accessibilityLabel)
        #expect(restored.accessibilityValue == "1")
        #expect(!priority.canReset)
    }

    private func descendants<T: UIView>(of view: UIView, type: T.Type) -> [T] {
        view.subviews.compactMap { $0 as? T } + view.subviews.flatMap { descendants(of: $0, type: type) }
    }
}

@MainActor
private final class OfflineCDNStore: CDNSettingsStore {
    var selected = CDNService.backupUrl
    var budget = 2.0
    var status = CDNSettingsStatus()
    var canEditHTTP2 = true
    var toggles: [CDNSettingsToggle: Bool] = [:]
    var opened: [UUID] = []
    var closed: [UUID] = []
    var samples = 0
    var sampleFails = false
    var measured: [CDNService] = []
    var sampleURLs: [String] = []
    var onMeasure: (() -> Void)?

    func isOn(_ toggle: CDNSettingsToggle) -> Bool { toggles[toggle] ?? false }
    func set(_ toggle: CDNSettingsToggle, enabled: Bool) { toggles[toggle] = enabled }
    func refreshNetwork() async {}
    func retest() async {}

    func beginMeasurement() -> UUID {
        let token = UUID()
        opened.append(token)
        return token
    }

    func endMeasurement(_ token: UUID) { closed.append(token) }

    func sampleURL() async throws -> String {
        samples += 1
        if sampleFails { throw CDNTestError.noStream }
        return "offline-sample"
    }

    func measure(_ service: CDNService, sampleURL: String) async -> CDNTestResult {
        measured.append(service)
        sampleURLs.append(sampleURL)
        onMeasure?()
        if service == .backupUrl { return CDNTestResult(speed: 0, error: "offline-error") }
        return CDNTestResult(speed: 6, error: nil)
    }
}
