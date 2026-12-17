import Observation
import UIKit

@MainActor
final class CDNSettingsPageController: UITableViewController {
    var onOpenPriority: (() -> Void)?
    private let state: CDNSettingsPageState
    private var store: any CDNSettingsStore { state.store }
    private var sections: [CDNSettingsPageState.Section] = []
    private var testTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var retired = false

    init(state: CDNSettingsPageState = CDNSettingsPageState()) {
        self.state = state
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        observeSettings()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired else { return }
        reload()
        refreshTask?.cancel()
        refreshTask = Task { [store] in
            guard !Task.isCancelled else { return }
            await store.refreshNetwork()
        }
    }

    func tearDown() {
        retired = true
        onOpenPriority = nil
        refreshTask?.cancel()
        testTask?.cancel()
    }

    private func observeSettings() {
        guard !retired else { return }
        withObservationTracking {
            _ = store.status
            _ = store.isOn(.http2)
            _ = store.canEditHTTP2
            tableView.tintColor = .biliAccent
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSettings() }
        }
        reload()
    }

    private func reload() {
        sections = state.sections
        tableView.reloadData()
    }

    private func reloadManual() {
        guard !retired, let index = sections.indices.last else { return }
        sections[index] = state.manualSection
        guard let window = tableView.window, !window.isHidden, !tableView.bounds.isEmpty else {
            // A probe may finish while Provider Priority covers this page.
            tableView.reloadData()
            return
        }
        UIView.performWithoutAnimation {
            tableView.reloadSections(IndexSet(integer: index), with: .none)
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        switch row {
        case .toggle(let toggle): return toggleCell(toggle)
        case .budget:
            return CDNSettingsCells.budget(store.budget) { [weak self] value in
                guard let self, !retired, store.budget != value else { return }
                store.budget = value
            }
        case .priority:
            let cell = valueCell(String(localized: "Provider Priority"), symbol: "arrow.up.arrow.down")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            return cell
        case .message(let message): return messageCell(message)
        case .best(let best): return CDNSettingsCells.node(best)
        case .retest:
            let status = store.status
            let time = status.lastTestAt?.formatted(.dateTime.hour().minute())
            return actionCell(String(localized: "Re-test Nodes"), symbol: "arrow.clockwise",
                              busy: status.isTesting, value: status.isTesting ? nil : time)
        case .saved: return valueCell(String(localized: "Saved Selection"), value: store.selected.label)
        case .test:
            let progress = "\(state.results.count)/\(CDNSettingsPageState.services.count)"
            return actionCell(String(localized: "Test CDN Speed"), symbol: "speedometer",
                              busy: state.isTesting, value: state.isTesting ? progress : nil)
        case .service(let service):
            return CDNSettingsCells.service(service, selected: state.isSelected(service),
                                            result: state.results[service])
        }
    }

    private func messageCell(_ message: CDNSettingsPageState.Message) -> UITableViewCell {
        switch message {
        case .network(let network):
            return valueCell(String(localized: "My Network"), value: network, style: .subheadline,
                             valueFont: CDNSettingsCells.captionDigits)
        case .warning:
            return valueCell(String(localized: "Fake-IP DNS server detected"), symbol: "exclamationmark.shield",
                             color: .secondaryLabel, tint: .systemOrange, style: .caption1)
        case .noNode:
            return valueCell(String(localized: "No node selected yet"), color: .secondaryLabel, style: .caption1)
        case .error(let error): return valueCell(error, color: .systemRed, style: .caption1)
        }
    }

    private func valueCell(_ title: String, symbol: String? = nil, value: String? = nil,
                           color: UIColor = .label, tint: UIColor = .biliAccent, style: UIFont.TextStyle = .body,
                           valueFont: UIFont? = nil, valueColor: UIColor = .secondaryLabel) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        var content = UIListContentConfiguration.valueCell()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: style)
        content.textProperties.color = color
        content.textProperties.numberOfLines = 0
        content.secondaryText = value
        if let valueFont { content.secondaryTextProperties.font = valueFont }
        content.secondaryTextProperties.color = valueColor
        content.secondaryTextProperties.numberOfLines = 0
        content.image = symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = tint
        cell.contentConfiguration = content
        return cell
    }

    private func actionCell(_ title: String, symbol: String, busy: Bool, value: String?) -> UITableViewCell {
        let cell = valueCell(title, symbol: symbol, value: value, color: .biliAccent,
                             valueFont: busy ? CDNSettingsCells.captionDigits : .preferredFont(forTextStyle: .caption1),
                             valueColor: busy ? .secondaryLabel : .tertiaryLabel)
        cell.accessibilityTraits = busy ? [.button, .notEnabled] : .button
        cell.isUserInteractionEnabled = !busy
        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        } else {
            cell.selectionStyle = .default
        }
        return cell
    }

    private func toggleCell(_ toggle: CDNSettingsToggle) -> UITableViewCell {
        let info: (title: String, symbol: String) = switch toggle {
        case .smart: (String(localized: "Smart CDN Selection"), "wand.and.stars")
        case .cellular: (String(localized: "Scale Probe on Cellular"), "antenna.radiowaves.left.and.right")
        case .http2: (String(localized: "HTTP/2 Probe"), "bolt.horizontal")
        case .fallback: (String(localized: "Automatic CDN Fallback"), "arrow.triangle.2.circlepath")
        case .blockPCDN: (String(localized: "Block PCDN"), "network.badge.shield.half.filled")
        }
        let cell = valueCell(info.title, symbol: info.symbol)
        let control = UISwitch()
        control.accessibilityLabel = info.title
        control.onTintColor = .biliAccent
        control.isOn = store.isOn(toggle)
        control.isEnabled = toggle != .http2 || store.canEditHTTP2
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, !retired, let control else { return }
            if toggle != .http2 || store.canEditHTTP2 {
                store.set(toggle, enabled: control.isOn)
            }
            control.isOn = store.isOn(toggle)
            if toggle == .smart { reload() }
        }, for: .valueChanged)
        cell.accessoryView = control
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !retired else { return }
        if tableView.window != nil, tableView.indexPathForSelectedRow == indexPath {
            tableView.deselectRow(at: indexPath, animated: true)
        }
        switch sections[indexPath.section].rows[indexPath.row] {
        case .priority: onOpenPriority?()
        case .retest:
            guard store.isOn(.smart), !store.status.isTesting else { return }
            Task { [store] in await store.retest() }
        case .service(let service):
            store.selected = service
            reloadManual()
        case .test:
            guard testTask == nil else { return }
            testTask = Task { [weak self, state] in
                await state.testAll { self?.reloadManual() }
                self?.testTask = nil
            }
        default: break
        }
    }
}
