import Foundation

struct CDNSettingsStatus {
    var client: SmartCDNSelector.ClientNetwork?
    var fakeIPDNSDetected = false
    var best: SmartCDNSelector.NodeReport?
    var isTesting = false
    var lastTestAt: Date?
}

enum CDNSettingsToggle {
    case smart, cellular, http2, fallback, blockPCDN
}

@MainActor
protocol CDNSettingsStore: AnyObject {
    var selected: CDNService { get set }
    var budget: Double { get set }
    var status: CDNSettingsStatus { get }
    var canEditHTTP2: Bool { get }
    func isOn(_ toggle: CDNSettingsToggle) -> Bool
    func set(_ toggle: CDNSettingsToggle, enabled: Bool)
    func refreshNetwork() async
    func retest() async
    func beginMeasurement() -> UUID
    func endMeasurement(_ token: UUID)
    func sampleURL() async throws -> String
    func measure(_ service: CDNService, sampleURL: String) async -> CDNTestResult
}

@MainActor
final class LiveCDNSettingsStore: CDNSettingsStore {
    private let smart = SmartCDNSelector.shared
    private let experiments = ExperimentalSettingsStore.shared

    var selected: CDNService {
        get { CDNService.current }
        set { CDNService.current = newValue }
    }

    var budget: Double {
        get { SmartCDNSelector.probeBudgetMB }
        set { SmartCDNSelector.probeBudgetMB = newValue }
    }

    var status: CDNSettingsStatus {
        CDNSettingsStatus(client: smart.client, fakeIPDNSDetected: smart.fakeIPDNSDetected,
                          best: smart.best, isTesting: smart.isTesting, lastTestAt: smart.lastTestAt)
    }

    var canEditHTTP2: Bool { experiments.storageError == nil }

    func isOn(_ toggle: CDNSettingsToggle) -> Bool {
        switch toggle {
        case .smart: SmartCDNSelector.isEnabled
        case .cellular: SmartCDNSelector.scaleProbeOnCellular
        case .http2: experiments.http2ProbeEnabled
        case .fallback: PlayerPlaybackPreferences.cdnFallbackEnabled
        case .blockPCDN: CDNHostPolicy.blockPCDN
        }
    }

    func set(_ toggle: CDNSettingsToggle, enabled: Bool) {
        switch toggle {
        case .smart:
            SmartCDNSelector.isEnabled = enabled
            PlayerLog.log("[SmartCDN] toggle → \(enabled ? "ON" : "OFF")")
            if enabled {
                Task { [smart] in await smart.warmUp(trigger: "toggle enabled", force: true) }
            } else {
                smart.invalidateCache(reason: "toggle disabled")
            }
        case .cellular: SmartCDNSelector.scaleProbeOnCellular = enabled
        case .http2: experiments.setHTTP2ProbeEnabled(enabled)
        case .fallback:
            PlayerPlaybackPreferences.cdnFallbackEnabled = enabled
            PlayerLog.log("[CDN] automatic fallback toggle → \(enabled ? "ON" : "OFF")")
        case .blockPCDN: CDNHostPolicy.blockPCDN = enabled
        }
    }

    func refreshNetwork() async { await smart.refreshClientNetwork(trigger: "settings opened") }
    func retest() async { await smart.warmUp(trigger: "manual re-test", force: true) }
    func beginMeasurement() -> UUID { smart.beginMeasurementWindow() }
    func endMeasurement(_ token: UUID) { smart.endMeasurementWindow(token) }
    func sampleURL() async throws -> String { try await CDNService.fetchSampleVideoURL() }
    func measure(_ service: CDNService, sampleURL: String) async -> CDNTestResult {
        await CDNService.testDownloadSpeed(service, sampleURL: sampleURL)
    }
}

@MainActor
final class CDNSettingsPageState {
    static let services: [CDNService] = [.baseUrl, .backupUrl] + CDNProvider.allCases.map(\.primaryService)

    enum Message {
        case network(String), warning, noNode, error(String)
    }

    enum Row {
        case toggle(CDNSettingsToggle), priority, budget
        case message(Message), best(SmartCDNSelector.NodeReport), retest
        case saved, test, service(CDNService)
    }

    struct Section {
        let title: String?
        let rows: [Row]
    }

    let store: any CDNSettingsStore
    private(set) var results: [CDNService: CDNTestResult] = [:]
    private(set) var isTesting = false
    private(set) var testError: String?

    init(store: any CDNSettingsStore = LiveCDNSettingsStore()) {
        self.store = store
    }

    var sections: [Section] {
        let smart = store.isOn(.smart)
        var sections = [Section(title: nil, rows: [.toggle(.smart)])]
        if smart {
            sections.append(Section(title: String(localized: "Automatic Selection Status"), rows: statusRows))
        }
        sections.append(Section(title: String(localized: "Automatic CDN Configuration"), rows: [
            .priority, .budget, .toggle(.cellular), .toggle(.http2),
        ]))
        sections.append(Section(title: nil, rows: [.toggle(.fallback)]))
        sections.append(Section(title: nil, rows: [.toggle(.blockPCDN)]))
        sections.append(manualSection)
        return sections
    }

    var manualSection: Section {
        var manual: [Row] = [.saved, .test]
        if let testError { manual.append(.message(.error(testError))) }
        manual += Self.services.map(Row.service)
        let title = store.isOn(.smart)
            ? String(localized: "Manual CDN Fallback") : String(localized: "Manual CDN Selection")
        return Section(title: title, rows: manual)
    }

    private var statusRows: [Row] {
        let status = store.status
        var rows: [Row] = []
        if let client = status.client {
            let parts = [client.ip, client.isp, client.province].filter { !$0.isEmpty }
            rows.append(.message(.network(parts.joined(separator: " / "))))
        }
        if status.fakeIPDNSDetected || status.client?.isPublicAddress == false {
            rows.append(.message(.warning))
        }
        if let best = status.best {
            rows.append(.best(best))
        } else if !status.isTesting {
            rows.append(.message(.noNode))
        }
        rows.append(.retest)
        return rows
    }

    func isSelected(_ service: CDNService) -> Bool {
        if let provider = service.provider { return store.selected.provider == provider }
        return store.selected == service
    }

    static func roundedBudget(_ value: Double) -> Double {
        min(8, max(0.5, (value * 2).rounded() / 2))
    }

    func testAll(onUpdate: () -> Void) async {
        guard !isTesting, !Task.isCancelled else { return }
        isTesting = true
        testError = nil
        results.removeAll()
        let token = store.beginMeasurement()
        defer {
            store.endMeasurement(token)
            isTesting = false
            onUpdate()
        }
        onUpdate()
        do {
            let url = try await store.sampleURL()
            for service in Self.services {
                try Task.checkCancellation()
                let result = await store.measure(service, sampleURL: url)
                try Task.checkCancellation()
                results[service] = result
                onUpdate()
            }
        } catch {
            if !Task.isCancelled { testError = error.localizedDescription }
        }
    }
}
