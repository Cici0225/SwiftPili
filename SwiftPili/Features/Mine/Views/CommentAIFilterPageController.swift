import Observation
import UIKit

@MainActor
final class CommentAIFilterPageController: UITableViewController {
    typealias Row = CommentAIFilterPageState.Row
    private let state: CommentAIFilterPageState
    private var groups: [CommentAIFilterPageState.Section] = []
    private var editors: [CommentAIFilterKeyword: CommentAIFilterKeywordCell] = [:]
    private var thresholdCell: CommentAIFilterThresholdCell?
    private weak var confirmation: UIAlertController?
    var open: ((CommentAIFilterScreen, ExperimentalAccessReceipt) -> Void)?

    init(state: CommentAIFilterPageState) {
        self.state = state
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = state.screen.title
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.keyboardDismissMode = .interactive
        SettingsHubMenuCell.register(in: tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        observe()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    func tearDown() {
        state.retire()
        open = nil
        confirmation?.dismiss(animated: false)
        NotificationCenter.default.removeObserver(self)
        viewIfLoaded?.endEditing(true)
    }

    private func observe() {
        guard !state.retired else { return }
        withObservationTracking {
            _ = state.store.commentAIFilter
            _ = state.store.storageError
            _ = state.store.isAllowed(.aiCommentFilter)
            _ = UIColor.biliAccent
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        refresh()
    }

    @objc private func refresh() {
        guard !state.retired else { return }
        let next = state.sections
        let tintChanged = tableView.tintColor != .biliAccent
        tableView.tintColor = .biliAccent
        thresholdCell?.refresh()
        for editor in editors.values { editor.setEnabled(state.canEdit) }
        guard next != groups || tintChanged else { return }
        let previous = groups
        groups = next
        // Keep both draft fields (and the keyboard) in place while the keyword lists change.
        if !tintChanged, state.screen == .rules, previous.count == next.count,
           previous.first == next.first, previous.dropFirst(3).elementsEqual(next.dropFirst(3)) {
            var inserted: [IndexPath] = []
            var removed: [IndexPath] = []
            for section in [1, 2] {
                for change in next[section].rows.difference(from: previous[section].rows) {
                    switch change {
                    case .insert(let index, _, _): inserted.append(IndexPath(row: index, section: section))
                    case .remove(let index, _, _): removed.append(IndexPath(row: index, section: section))
                    }
                }
            }
            tableView.performBatchUpdates {
                self.tableView.deleteRows(at: removed, with: .automatic)
                self.tableView.insertRows(at: inserted, with: .automatic)
                self.tableView.reloadSections(IndexSet(integer: 3), with: .none)
            }
            return
        }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { groups.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { groups[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { groups[section].title }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { groups[section].footer }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        typealias Cells = CommentAIFilterPageCells
        let row = groups[path.section].rows[path.row]
        switch row {
        case .master(let value):
            return Cells.toggle(CommentAIFilterScreen.settings.title, symbol: "sparkle.magnifyingglass",
                                value: value, enabled: state.store.storageError == nil) { [weak self] enabled in
                guard let self else { return false }
                let saved = state.grant(enabled)
                refresh()
                return saved
            }
        case .mode(let selected):
            return menu(path, String(localized: "Filter Mode"), "line.3.horizontal.decrease.circle",
                        CommentAIFilterMode.allCases, selected, \.localizedTitle, \.mode)
        case .sensitivity(let selected):
            return menu(path, String(localized: "Sensitivity"), "dial.medium",
                        CommentAIFilterSensitivityOption.allCases, selected, \.localizedTitle, \.sensitivitySelection)
        case .threshold:
            if let thresholdCell { return thresholdCell }
            let cell = CommentAIFilterThresholdCell(state: state)
            thresholdCell = cell
            return cell
        case .refiner(let value, let available):
            return Cells.toggle(String(localized: "On-Device Model Refiner"), symbol: "cpu", value: value,
                                enabled: available && state.canEdit) { [state] in state.setRefiner($0) }
        case .link(let target, let summary):
            let symbol = target == .rules ? "checklist" : "person.badge.shield.checkmark"
            let cell = Cells.value(target.title, symbol: symbol, detail: summary)
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityTraits.insert(.button)
            return cell
        case .dimension(let name, let symbol, let key, let value):
            return Cells.toggle(name, symbol: symbol, value: value, enabled: state.canEdit) { [state] enabled in
                state.edit { $0.rules[keyPath: key] = enabled }
            }
        case .editor(let kind):
            if let cell = editors[kind] { return cell }
            let cell = CommentAIFilterKeywordCell(kind: kind) { [state] in state.add($0, to: kind) }
            cell.setEnabled(state.canEdit)
            editors[kind] = cell
            return cell
        case .keyword(_, let word): return Cells.value(word)
        case .author(let mid, let name): return Cells.author(mid: mid, name: name)
        case .empty: return Cells.empty()
        case .reset, .clear:
            let reset = row == .reset
            let title = reset ? String(localized: "Reset to Default Rules") : String(localized: "Clear Whitelist")
            let cell = Cells.value(title, symbol: reset ? "arrow.counterclockwise" : "trash", color: .systemRed,
                                   enabled: reset ? state.canReset : state.canEdit)
            cell.accessibilityTraits.insert(.button)
            cell.selectionStyle = .default
            return cell
        case .error(let error): return Cells.value(error, color: .systemRed)
        case .disabled:
            return Cells.value(String(localized: "AI comment auto-filter is disabled in Experimental Features."),
                               color: .secondaryLabel)
        }
    }

    private func menu<T: Equatable>(_ path: IndexPath, _ title: String, _ symbol: String, _ options: [T],
                                    _ selected: T, _ label: (T) -> String,
                                    _ key: WritableKeyPath<CommentAIFilterConfiguration, T>) -> UITableViewCell {
        let cell = SettingsHubMenuCell.dequeue(from: tableView, at: path)
        let actions = options.map { option in
            UIAction(title: label(option), state: option == selected ? .on : .off) { [weak self] _ in
                guard let self, state.canEdit, option != selected else { return }
                let saved = state.edit { $0[keyPath: key] = option }
                if saved { refresh() } else { tableView.reloadData() }
            }
        }
        cell.configure(title: title, symbol: symbol, tint: .secondaryLabel, value: label(selected), actions: actions,
                       enabled: state.canEdit)
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        guard !state.retired, groups.indices.contains(path.section), groups[path.section].rows.indices.contains(path.row) else { return }
        tableView.deselectRow(at: path, animated: true)
        let row = groups[path.section].rows[path.row]
        switch row {
        case .link(let screen, _):
            if let access = state.liveAccess { open?(screen, access) }
        case .reset, .clear:
            guard state.canEdit, row != .reset || state.canReset, presentedViewController == nil else { return }
            let title = row == .reset ? String(localized: "Reset all detection rules to default?")
                                      : String(localized: "Clear all whitelisted authors?")
            let action = row == .reset ? String(localized: "Reset Rules") : String(localized: "Clear Whitelist")
            let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: action, style: .destructive) { [state] _ in _ = state.confirm(row) })
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.popoverPresentationController?.sourceView = tableView
            alert.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
            confirmation = alert
            present(alert, animated: true)
        default: break
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath)
        -> UISwipeActionsConfiguration? {
        guard state.canEdit, groups.indices.contains(path.section), groups[path.section].rows.indices.contains(path.row) else { return nil }
        let row = groups[path.section].rows[path.row]
        switch row {
        case .keyword, .author:
            let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [state] _, _, done in
                done(state.remove(row))
            }
            delete.image = UIImage(systemName: "trash")
            return UISwipeActionsConfiguration(actions: [delete])
        default: return nil
        }
    }
}
