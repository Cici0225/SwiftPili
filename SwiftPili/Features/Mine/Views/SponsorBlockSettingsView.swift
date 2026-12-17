import Observation
import UIKit

@MainActor
protocol SponsorBlockSettingsStore: AnyObject {
    var isEnabled: Bool { get set }
    var showOnProgressBar: Bool { get set }
    var showSkipNotice: Bool { get set }
    var minVotes: Int { get set }
    var skippedCount: Int { get }
    var skippedSeconds: Double { get }
    var privateUserID: String { get set }
    var serverChoice: SponsorBlockServerChoice { get set }
    var customServer: String { get set }
    func action(for category: SponsorCategory) -> SponsorAction
    func setAction(_ action: SponsorAction, for category: SponsorCategory)
    func resetStats()
}

extension SponsorBlockManager: SponsorBlockSettingsStore {}

@MainActor
final class SponsorBlockSettingsPageController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case master, categories, filtering, display, statistics, contribution, server
    }

    private let store: any SponsorBlockSettingsStore
    private let userID = UITextField()
    private let server = UITextField()
    private let warning = UILabel()
    private let save = UIButton(type: .system)
    private let contributionCell = UITableViewCell()
    private let serverCell = UITableViewCell()
    private let saveCell = UITableViewCell()
    private var retired = false
    private(set) var sections: [SettingsFormSection] = []

    init(store: any SponsorBlockSettingsStore) {
        self.store = store
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "SponsorBlock")
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.keyboardDismissMode = .interactive
        SettingsHubMenuCell.register(in: tableView)
        configureEditors()
        observeSettings()
    }

    func tearDown() {
        retired = true
        viewIfLoaded?.endEditing(true)
        sections = []
        if isViewLoaded { tableView.reloadData() }
    }

    private func observeSettings() {
        guard !retired else { return }
        let next = withObservationTracking {
            tableView.tintColor = .biliAccent
            _ = store.customServer
            return makeSections()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSettings() }
        }
        let previous = sections
        sections = next
        updateValidation()
        guard !previous.isEmpty else { tableView.reloadData(); return }
        // A skip during playback must not replace a field being edited.
        let changed = IndexSet(next.indices.filter { index in
            !next[index].rows.elementsEqual(previous[index].rows) { $0.matchesPresentation(of: $1) }
        })
        if !changed.isEmpty { tableView.reloadSections(changed, with: .none) }
    }

    private func makeSections() -> [SettingsFormSection] {
        let categories = SponsorCategory.allCases.map { category in
            SettingsFormRow.menu(category.displayName, "square.fill", values: SponsorAction.allCases,
                                 selected: store.action(for: category), label: \.label) { [weak self] action in
                self?.store.setAction(action, for: category)
            }
        }
        let scores = [String(localized: "Include Down-voted"), String(localized: "Hide Down-voted"),
                      String(localized: "Only Up-voted")]
        var servers: [SettingsFormRow] = [
            .menu(String(localized: "Server"), "server.rack", values: SponsorBlockServerChoice.allCases,
                  selected: store.serverChoice, label: { $0.hostname ?? String(localized: "Custom") }) { [weak self] in
                self?.store.serverChoice = $0
            }
        ]
        if store.serverChoice == .custom {
            servers.append(.init(String(localized: "Custom Server"), nil, .text))
            servers.append(.init(String(localized: "Save"), nil, .text))
        }
        return [
            .init(nil, [.init(String(localized: "Enable SponsorBlock"), "shield.lefthalf.filled",
                              .toggle(store.isEnabled) { [weak self] in self?.store.isEnabled = $0 })]),
            .init(String(localized: "Categories"), categories),
            .init(String(localized: "Filtering"), [
                .menu(String(localized: "Segment Score"), "hand.thumbsup", values: [-1, 0, 1],
                      selected: store.minVotes, label: { (-1...1).contains($0) ? scores[$0 + 1] : "" }) { [weak self] in
                    self?.store.minVotes = $0
                }
            ]),
            .init(String(localized: "Display"), [
                .init(String(localized: "Show on Progress Bar"), "chart.bar",
                      .toggle(store.showOnProgressBar) { [weak self] in self?.store.showOnProgressBar = $0 }),
                .init(String(localized: "Skip Notice"), "bell.badge",
                      .toggle(store.showSkipNotice) { [weak self] in self?.store.showSkipNotice = $0 })
            ]),
            .init(String(localized: "Statistics"), [
                .init(String(localized: "Segments Skipped"), "forward", value: "\(store.skippedCount)", .text),
                .init(String(localized: "Time Saved"), "clock.arrow.circlepath",
                      value: FormatUtils.duration(Int(store.skippedSeconds)), .text),
                .init(String(localized: "Reset Statistics"), "arrow.counterclockwise",
                      .destructive { [weak self] in self?.confirmReset() })
            ]),
            .init(String(localized: "Contribution"), [.init(String(localized: "User ID"), nil, .text)]),
            .init(nil, servers)
        ]
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let section = Section.allCases[path.section]
        if section == .contribution { return contributionCell }
        if section == .server, path.row > 0 { return path.row == 1 ? serverCell : saveCell }
        let row = sections[path.section].rows[path.row]
        if case .menu(let choices) = row.control {
            let actions = choices.map { choice in
                UIAction(title: choice.label, state: choice.selected ? .on : .off) { [weak self] _ in
                    guard let self, !retired, !choice.selected else { return }
                    choice.select()
                }
            }
            if section == .categories {
                return categoryCell(SponsorCategory.allCases[path.row], value: row.value, actions: actions)
            }
            let cell = SettingsHubMenuCell.dequeue(from: tableView, at: path)
            cell.configure(title: row.title, symbol: row.symbol ?? "", tint: .secondaryLabel,
                           value: row.value ?? "", actions: actions)
            return cell
        }
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.valueCell()
        content.text = row.title
        content.textProperties.numberOfLines = 0
        content.image = row.symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = .secondaryLabel
        cell.selectionStyle = .none
        switch row.control {
        case .toggle(let value, let change):
            let toggle = UISwitch()
            toggle.isOn = value
            toggle.onTintColor = .biliAccent
            toggle.accessibilityLabel = row.title
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, !retired, let toggle else { return }
                change(toggle.isOn)
            }, for: .valueChanged)
            cell.accessoryView = toggle
        case .destructive:
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed
            cell.accessibilityTraits.insert(.button)
            cell.selectionStyle = .default
        case .text:
            content.secondaryText = row.value
            content.secondaryTextProperties.font = .monospacedDigitSystemFont(
                ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        default: break
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !retired, sections.indices.contains(path.section), sections[path.section].rows.indices.contains(path.row),
              case .destructive(let perform) = sections[path.section].rows[path.row].control else { return }
        perform()
    }

    private func confirmReset() {
        guard !retired, presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Reset skip statistics?"), message: nil,
                                      preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Reset"), style: .destructive) { [weak self] _ in
            guard let self, !retired else { return }
            store.resetStats()
        })
        alert.popoverPresentationController?.sourceView = tableView
        let resetPath = IndexPath(row: 2, section: Section.statistics.rawValue)
        alert.popoverPresentationController?.sourceRect = tableView.rectForRow(at: resetPath)
        present(alert, animated: true)
    }
}

private extension SponsorBlockSettingsPageController {
    func categoryCell(_ category: SponsorCategory, value: String?, actions: [UIAction]) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        cell.isAccessibilityElement = false
        let swatch = UIView()
        swatch.backgroundColor = category.color
        swatch.layer.cornerRadius = AppRadius.badge
        swatch.layer.cornerCurve = .continuous
        swatch.layer.borderWidth = AppStroke.hairlineWidth
        swatch.layer.borderColor = UIColor.label.withAlphaComponent(0.12).cgColor
        swatch.widthAnchor.constraint(equalToConstant: 14).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 14).isActive = true
        var content = UIListContentConfiguration.valueCell()
        content.directionalLayoutMargins = .zero
        content.text = category.displayName
        content.textProperties.numberOfLines = 0
        content.secondaryText = value
        content.secondaryTextProperties.numberOfLines = 0
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))
        chevron.tintColor = .secondaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = UIListContentView(configuration: content)
        label.accessibilityElementsHidden = true
        let stack = UIStackView(arrangedSubviews: [swatch, label, chevron])
        stack.alignment = .center
        stack.spacing = 10
        cell.installCDNStack([stack], axis: .vertical)
        let button = UIButton(type: .system)
        button.accessibilityLabel = category.displayName
        button.accessibilityValue = value
        button.menu = UIMenu(options: .singleSelection, children: actions)
        button.showsMenuAsPrimaryAction = true
        button.frame = cell.contentView.bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cell.contentView.addSubview(button)
        return cell
    }

    func configureEditors() {
        for field in [userID, server] {
            field.font = .preferredFont(forTextStyle: .body)
            field.adjustsFontForContentSizeCategory = true
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.returnKeyType = .done
            field.addTarget(self, action: #selector(submit(_:)), for: .editingDidEndOnExit)
        }
        for cell in [contributionCell, serverCell, saveCell] {
            cell.isAccessibilityElement = false
            cell.selectionStyle = .none
        }
        let name = UILabel()
        name.text = String(localized: "User ID")
        name.font = .preferredFont(forTextStyle: .body)
        name.adjustsFontForContentSizeCategory = true
        name.numberOfLines = 0
        let icon = UIImageView(image: UIImage(systemName: "person.text.rectangle"))
        icon.tintColor = .secondaryLabel
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        userID.text = store.privateUserID
        userID.placeholder = String(localized: "Auto-generated")
        userID.accessibilityLabel = name.text
        userID.textAlignment = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .left : .right
        userID.textColor = .secondaryLabel
        userID.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        userID.setContentHuggingPriority(.defaultLow, for: .horizontal)
        userID.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        contributionCell.installCDNStack([icon, name, userID])

        server.text = store.customServer
        server.placeholder = String(localized: "Custom Server")
        server.accessibilityLabel = server.placeholder
        server.keyboardType = .URL
        server.addTarget(self, action: #selector(updateValidation), for: .editingChanged)
        warning.text = String(localized: "Enter a valid SponsorBlock server URL.")
        warning.textColor = .secondaryLabel
        warning.font = .preferredFont(forTextStyle: .body)
        warning.adjustsFontForContentSizeCategory = true
        warning.numberOfLines = 0
        warning.isHidden = true
        serverCell.installCDNStack([server, warning], axis: .vertical)
        save.setTitle(String(localized: "Save"), for: .normal)
        save.titleLabel?.font = .preferredFont(forTextStyle: .body)
        save.titleLabel?.adjustsFontForContentSizeCategory = true
        save.contentHorizontalAlignment = .leading
        save.addTarget(self, action: #selector(commitServer), for: .touchUpInside)
        saveCell.installCDNStack([save], axis: .vertical)
    }

    @objc func submit(_ field: UITextField) {
        guard !retired else { return }
        if field === userID {
            let trimmed = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            store.privateUserID = trimmed
            field.text = trimmed
        } else {
            commitServer()
        }
        field.resignFirstResponder()
    }

    private var serverDraft: String {
        (server.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @objc func updateValidation() {
        guard !retired else { return }
        let valid = SponsorBlockServerChoice.endpoint(for: serverDraft) != nil
        save.isEnabled = store.serverChoice == .custom && valid && serverDraft != store.customServer
        let hide = valid || (server.text ?? "").isEmpty
        guard warning.isHidden != hide else { return }
        warning.isHidden = hide
        if serverCell.window != nil { tableView.performBatchUpdates(nil) }
    }

    @objc func commitServer() {
        guard !retired, store.serverChoice == .custom,
              SponsorBlockServerChoice.endpoint(for: serverDraft) != nil, serverDraft != store.customServer else { return }
        store.customServer = serverDraft
        server.text = store.customServer
        updateValidation()
    }
}
