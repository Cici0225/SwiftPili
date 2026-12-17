import Observation
import UIKit

@MainActor
final class ExperimentalSettingsPageController: UITableViewController {
    private let experiments = ExperimentalSettingsStore.shared
    private var retired = false
    private var state: SettingsHubExperimentState {
        SettingsHubExperimentState(snapshot: experiments.snapshot, storageError: experiments.storageError)
    }

    private enum Section: Int, CaseIterable {
        case general, network
        #if DEBUG
        case engine
        #endif
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.allowsSelection = false
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "toggle")
        #if DEBUG
        SettingsHubMenuCell.register(in: tableView)
        #endif
        observeSettings()
    }

    func tearDown() { retired = true }

    private func observeSettings() {
        guard !retired else { return }
        withObservationTracking {
            _ = state
            tableView.tintColor = .biliAccent
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSettings() }
        }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section.allCases[section] {
        case .general: nil
        case .network: String(localized: "Network Experiments")
        #if DEBUG
        case .engine: String(localized: "Playback Engine Experiments")
        #endif
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .general: state.storageError == nil ? 1 : 2
        case .network: 1
        #if DEBUG
        case .engine: 2
        #endif
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let current = state
        switch Section.allCases[indexPath.section] {
        case .general:
            if indexPath.row == 1 {
                let cell = UITableViewCell()
                var content = UIListContentConfiguration.cell()
                content.text = current.storageError
                content.textProperties.color = .systemRed
                content.textProperties.numberOfLines = 0
                cell.contentConfiguration = content
                return cell
            }
            return toggle(at: indexPath, title: String(localized: "Experimental Features"), symbol: "flask",
                          isOn: current.snapshot.masterEnabled, enabled: current.canEdit) { [weak self] value in
                guard let self, !self.retired, self.state.canEdit else { return false }
                return self.experiments.setMasterEnabled(value)
            }
        case .network:
            return toggle(at: indexPath, title: String(localized: "HTTP/2 Probe"), symbol: "bolt.horizontal",
                          isOn: current.probeGranted, enabled: current.canEditProbe) { [weak self] value in
                guard let self, !self.retired, self.state.canEditProbe else { return false }
                return self.experiments.setGranted(value, for: .http2Probe)
            }
        #if DEBUG
        case .engine:
            let overrides = current.snapshot.diagnosticOverrides
            if indexPath.row == 0 {
                let cell = SettingsHubMenuCell.dequeue(from: tableView, at: indexPath)
                let actions = PlayerEngineKind.userSelectableCases.map { kind in
                    let selected = kind == overrides.vodEngine
                    return UIAction(title: kind.displayName, state: selected ? .on : .off) { [weak self] _ in
                        _ = self?.updateOverrides { $0.vodEngine = kind }
                    }
                }
                cell.configure(title: String(localized: "VOD Engine"), symbol: "gearshape.2", tint: .biliAccent,
                               value: overrides.vodEngine.displayName, actions: actions, enabled: current.canEditEngine)
                return cell
            }
            return toggle(at: indexPath, title: String(localized: "Pin Live Engine"), symbol: "pin",
                          isOn: overrides.livePin, enabled: current.canEditEngine) { [weak self] value in
                self?.updateOverrides { $0.livePin = value } ?? false
            }
        #endif
        }
    }

    private func toggle(
        at indexPath: IndexPath, title: String, symbol: String, isOn: Bool, enabled: Bool,
        change: @escaping (Bool) -> Bool
    ) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "toggle", for: indexPath)
        var content = UIListContentConfiguration.cell()
        content.text = title
        content.textProperties.numberOfLines = 0
        content.textProperties.color = enabled ? .label : .secondaryLabel
        content.image = UIImage(systemName: symbol)
        content.imageProperties.tintColor = enabled ? .biliAccent : .secondaryLabel
        content.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 0)
        cell.contentConfiguration = content
        let control = UISwitch()
        control.isOn = isOn
        control.isEnabled = enabled
        control.onTintColor = .biliAccent
        control.accessibilityLabel = title
        control.addAction(UIAction { [weak control] _ in
            guard let control else { return }
            if !change(control.isOn) { control.setOn(isOn, animated: true) }
        }, for: .valueChanged)
        cell.accessoryView = control
        return cell
    }

    #if DEBUG
    private func updateOverrides(_ edit: (inout ExperimentalDiagnosticOverrides) -> Void) -> Bool {
        guard !retired, state.canEditEngine else { return false }
        var overrides = experiments.snapshot.diagnosticOverrides
        edit(&overrides)
        return experiments.updateDiagnosticOverrides(overrides)
    }
    #endif
}
