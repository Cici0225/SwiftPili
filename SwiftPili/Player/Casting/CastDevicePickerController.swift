import Observation
import UIKit

@MainActor
protocol CastDeviceSource: AnyObject {
    var state: PlayerCastState { get }
    var discoveredDevices: [DLNADevice] { get }
    var isScanning: Bool { get }
    func startDiscovery()
    func stopDiscovery()
    func connectDLNA(_ device: DLNADevice)
    func requestDisconnectFromUI()
    func beginAirPlaySelectionAndPresentSystemPicker()
}

extension PlayerCastingController: CastDeviceSource {}

final class CastDevicePickerController: UITableViewController {
    private enum Action: Equatable {
        case airPlay, disconnect(PlayerCastState), retry, rescan, connect(DLNADevice)
    }

    private struct Row: Equatable {
        let title: String
        let symbol: String
        var detail: String?
        var identifier: String?
        var active = false
        var busy = false
        var action: Action?
    }

    private struct Section: Equatable {
        let title: String
        let rows: [Row]
    }

    private let source: any CastDeviceSource
    private var sections: [Section] = []
    private var lastAttempt: DLNADevice?
    private var pendingID: String?
    private var visible = false
    private var retired = false
    private var revision = 0
    var onClose: (() -> Void)?

    init(source: any CastDeviceSource) {
        self.source = source
        super.init(style: .insetGrouped)
        title = String(localized: "Cast to TV")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cast")
        tableView.estimatedRowHeight = 62
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !visible, !retired else { return }
        visible = true
        source.startDiscovery()
        refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopDiscovery()
    }

    private func stopDiscovery() {
        guard visible else { return }
        visible = false
        revision &+= 1
        source.stopDiscovery()
    }

    func detach() {
        retired = true
        onClose = nil
        stopDiscovery()
    }

    @objc private func close() {
        guard !retired else { return }
        let dismiss = onClose
        detach()
        dismiss?()
    }

    private func refresh() {
        guard visible, !retired else { return }
        if let pendingID {
            switch source.state {
            case .castingDLNA(let device) where device.id == pendingID:
                close()
                return
            case .connecting: break
            default: self.pendingID = nil
            }
        }
        let next = withObservationTracking {
            makeSections()
        } onChange: { [weak self, revision] in
            Task { @MainActor in
                guard let self, self.revision == revision else { return }
                self.refresh()
            }
        }
        guard next != sections else { return }
        sections = next
        tableView.reloadData()
    }

    private func makeSections() -> [Section] {
        let state = source.state
        var devices = source.discoveredDevices
        var result: [Section] = []
        var airPlay = [Row(title: String(localized: "AirPlay & Screen Mirroring"), symbol: "airplayvideo",
                           detail: String(localized: "Use Apple TV, HomePod, or AirPlay 2 TVs"),
                           identifier: "cast.airPlayCard", action: .airPlay)]
        let end = Row(title: String(localized: "End Casting"), symbol: "stop.circle", action: .disconnect(state))
        var activeID: String?
        var connecting: String?
        switch state {
        case .failed(let message):
            result.append(Section(title: String(localized: "Casting Failed"), rows: [
                Row(title: String(localized: "Retry"), symbol: "exclamationmark.triangle.fill",
                    detail: message, action: .retry)
            ]))
        case .castingAirPlay(let name):
            airPlay[0].active = true
            airPlay[0].detail = String(format: String(localized: "AirPlay to %@"), name)
            airPlay.append(Row(title: String(localized: "Choose AirPlay Device"), symbol: "airplayaudio", action: .airPlay))
            airPlay.append(end)
        case .castingDLNA(let device):
            activeID = device.id
            if !devices.contains(where: { $0.id == device.id }) { devices.insert(device, at: 0) }
        case .connecting(let name): connecting = name
        case .idle: break
        }
        result.append(Section(title: String(localized: "AirPlay"), rows: airPlay))
        var rows: [Row] = []
        if devices.isEmpty {
            rows.append(Row(title: source.isScanning ? String(localized: "Scanning local network…") : String(localized: "No DLNA Devices Found"),
                            symbol: source.isScanning ? "wifi" : "tv.slash",
                            detail: String(localized: "Make sure your phone and TV/projector are on the same Wi-Fi and Local Network access is allowed."),
                            busy: source.isScanning))
        }
        for device in devices {
            let active = device.id == activeID
            let busy = connecting != nil && (pendingID.map { $0 == device.id } ?? (connecting == device.friendlyName))
            let info = [device.manufacturer, device.modelName].compactMap {
                $0?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }.joined(separator: " - ")
            let detail = busy ? String(format: String(localized: "Connecting to %@…"), device.friendlyName) : info
            rows.append(Row(title: device.friendlyName, symbol: active ? "tv.fill" : "tv",
                            detail: detail.isEmpty ? nil : detail, identifier: "cast.device.\(device.id)",
                            active: active, busy: busy, action: active || busy ? nil : .connect(device)))
            if active { rows.append(end) }
        }
        rows.append(Row(title: String(localized: "Rescan"), symbol: "arrow.clockwise", identifier: "cast.rescanDLNA",
                        busy: source.isScanning && !devices.isEmpty, action: .rescan))
        result.append(Section(title: String(localized: "LAN TV & Projectors (DLNA)"), rows: rows))
        return result
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].title }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let row = sections[path.section].rows[path.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "cast", for: path)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = row.title
        content.secondaryText = row.detail
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.color = row.active || row.busy ? .biliAccent : .secondaryLabel
        content.image = UIImage(systemName: row.symbol)
        content.imageProperties.tintColor = .biliAccent
        cell.accessoryView = nil
        cell.accessoryType = row.active ? .checkmark : .none
        cell.selectionStyle = row.action == nil ? .none : .default
        cell.accessibilityIdentifier = row.identifier
        cell.accessibilityTraits = row.action == nil ? .staticText : .button
        if row.active { cell.accessibilityTraits.insert(.selected) }
        switch row.action {
        case .disconnect:
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed
        case .connect, .airPlay: if !row.active { cell.accessoryType = .disclosureIndicator }
        case .retry: content.imageProperties.tintColor = .systemOrange
        case .rescan: content.textProperties.color = .biliAccent
        case nil: break
        }
        if row.busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard visible, !retired, sections.indices.contains(path.section),
              sections[path.section].rows.indices.contains(path.row),
              let action = sections[path.section].rows[path.row].action else { return }
        let current = makeSections()
        guard current.indices.contains(path.section), current[path.section].rows.indices.contains(path.row),
              current[path.section].rows[path.row].action == action else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch action {
        case .airPlay, .disconnect(.castingAirPlay):
            close()
            Task { @MainActor [source] in
                try? await Task.sleep(for: .milliseconds(320))
                if case .disconnect(let expected) = action {
                    if source.state == expected { source.requestDisconnectFromUI() }
                } else {
                    source.beginAirPlaySelectionAndPresentSystemPicker()
                }
            }
        case .disconnect: source.requestDisconnectFromUI()
        case .rescan: source.startDiscovery()
        case .retry:
            guard let lastAttempt else { source.startDiscovery(); return }
            connect(source.discoveredDevices.first { $0.id == lastAttempt.id } ?? lastAttempt)
        case .connect(let device): connect(device)
        }
    }

    private func connect(_ device: DLNADevice) {
        lastAttempt = device
        pendingID = device.id
        source.connectDLNA(device)
    }
}
