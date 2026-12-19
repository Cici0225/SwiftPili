import Observation
import UIKit

enum SettingsDetail: Hashable {
    case quality(QualityPreference)
    case gridLayout, colors, channels, equalizer, enhancement, danmaku, subtitles, sponsorBlock
    case localFilter, aiFilter, commentCheck, blocked, cdn, reports, experiments, wizard, backup, about
}

enum SettingsScreen: Equatable {
    case category(SettingsCategory), quickQuality, picker(QualityPreference)

    var title: String {
        switch self {
        case .category(let category): category.localizedTitle
        case .quickQuality: String(localized: "Default Video Quality")
        case .picker(let preference): preference.title
        }
    }
}

@MainActor
struct SettingsFormRow {
    enum Control {
        case link(SettingsDetail)
        case toggle(Bool, (Bool) -> Void)
        case menu([PlayerFormRow.Choice])
        case choice(Bool, () -> Void)
        case destructive(() -> Void)
        case text
    }

    let title: String
    let symbol: String?
    let value: String?
    let enabled: Bool
    let control: Control

    init(_ title: String, _ symbol: String? = nil, value: String? = nil, enabled: Bool = true, _ control: Control) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.enabled = enabled
        self.control = control
    }

    static func menu<T: Equatable>(_ title: String, _ symbol: String, values: [T], selected: T,
                                   label: (T) -> String, set: @escaping (T) -> Void) -> Self {
        let choices = values.map { value in
            PlayerFormRow.Choice(label: label(value), selected: value == selected, enabled: true) { set(value) }
        }
        return Self(title, symbol, value: label(selected), .menu(choices))
    }

    static func preference(_ title: String, _ symbol: String, key: String, fallback: Bool = false,
                           enabled: Bool = true, changed: @escaping (Bool) -> Void = { _ in }) -> Self {
        let current = UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
        return Self(title, symbol, enabled: enabled, .toggle(current) { value in
            UserDefaults.standard.set(value, forKey: key)
            changed(value)
        })
    }

    static func onOff(_ value: Bool) -> String { value ? String(localized: "On") : String(localized: "Off") }

    func matchesPresentation(of other: Self) -> Bool {
        guard title == other.title, value == other.value, symbol == other.symbol, enabled == other.enabled else { return false }
        switch (control, other.control) {
        case let (.toggle(lhs, _), .toggle(rhs, _)), let (.choice(lhs, _), .choice(rhs, _)): return lhs == rhs
        case let (.link(lhs), .link(rhs)): return lhs == rhs
        case let (.menu(lhs), .menu(rhs)):
            return lhs.elementsEqual(rhs) { $0.label == $1.label && $0.selected == $1.selected && $0.enabled == $1.enabled }
        case (.text, .text), (.destructive, .destructive): return true
        default: return false
        }
    }
}

@MainActor
struct SettingsFormSection {
    let title: String?
    let rows: [SettingsFormRow]

    init(_ title: String?, _ rows: [SettingsFormRow]) {
        self.title = title
        self.rows = rows
    }
}

@MainActor
final class SettingsCategoryController: UITableViewController {
    let screen: SettingsScreen
    let experiments = ExperimentalSettingsStore.shared
    var onOpen: ((SettingsDetail) -> Void)?
    private(set) var sections: [SettingsFormSection] = []
    private var revision = 0
    private var observing = false
    private var retired = false
    private var refreshTask: Task<Void, Never>?
    private var cacheTask: Task<Void, Never>?
    private(set) var clearingCache = false
    private(set) var cacheSize = "…"
    private let sheet = PageNavigationSheet()

    init(screen: SettingsScreen) {
        self.screen = screen
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = screen.title
        tableView.backgroundColor = .systemGroupedBackground
        tableView.cellLayoutMarginsFollowReadableWidth = true
        SettingsHubMenuCell.register(in: tableView)
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired else { return }
        reload()
        switch screen {
        case .category(.networkStorage): measureCache()
        case .category(.communityPrivacy):
            refreshTask?.cancel()
            refreshTask = Task {
                guard !Task.isCancelled else { return }
                await HistoryPrivacyStore.shared.syncFromCloud()
            }
        default: break
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        refreshTask?.cancel()
        if !clearingCache { cacheTask?.cancel() }
    }

    func tearDown() {
        retired = true
        onOpen = nil
        refreshTask?.cancel()
        cacheTask?.cancel()
        NotificationCenter.default.removeObserver(self)
        sheet.dismiss(animated: false)
        sections = []
    }

    @objc nonisolated private func defaultsChanged() {
        Task { @MainActor [weak self] in
            guard let self, viewIfLoaded?.window != nil else { return }
            reload(skipUnchanged: true)
        }
    }

    private func build() -> [SettingsFormSection] {
        switch screen {
        case .category(.appearanceLayout): appearanceSections()
        case .category(.playbackBehavior): playbackSections()
        case .category(.avHaptics): hapticsSections()
        case .category(.overlaysHub): overlaySections()
        case .category(.communityPrivacy): communitySections()
        case .category(.networkStorage): networkSections()
        case .category(.diagnosticsAbout): diagnosticsSections()
        case .quickQuality: [qualitySection(videoOnly: true)]
        case .picker(let preference): [SettingsFormSection(nil, preference.choices)]
        }
    }

    private func reload(skipUnchanged: Bool = false) {
        guard !retired else { return }
        if observing {
            let next = build()
            if skipUnchanged, sections.elementsEqual(next, by: { lhs, rhs in
                lhs.title == rhs.title && lhs.rows.elementsEqual(rhs.rows) { $0.matchesPresentation(of: $1) }
            }) { return }
            sections = next
        } else {
            observing = true
            sections = withObservationTracking { build() } onChange: { [weak self] in
                Task { @MainActor in
                    self?.observing = false
                    self?.reload()
                }
            }
        }
        revision &+= 1
        tableView.reloadData()
    }

    func measureCache(clear: Bool = false) {
        guard !retired, !clearingCache else { return }
        cacheTask?.cancel()
        clearingCache = clear
        if clear { reload() }
        cacheTask = Task { [weak self] in
            if clear { await CacheManager.clearAll() }
            guard !Task.isCancelled else { return }
            let size = await CacheManager.currentDiskUsage()
            guard let self, !Task.isCancelled, !retired else { return }
            clearingCache = false
            cacheSize = CacheManager.format(size)
            reload()
        }
    }

    func confirmCacheClear() {
        guard !retired, !clearingCache, presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Clear all cached images and data?"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Clear Cache"), style: .destructive) { [weak self] _ in
            self?.measureCache(clear: true)
        })
        present(alert, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].title }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let row = sections[path.section].rows[path.row]
        if case .menu(let choices) = row.control {
            let cell = SettingsHubMenuCell.dequeue(from: tableView, at: path)
            let actions = choices.map { choice in
                UIAction(title: choice.label, state: choice.selected ? .on : .off) { [weak self, revision] _ in
                    guard let self, !retired, self.revision == revision, row.enabled, !choice.selected else { return }
                    choice.select()
                    reload()
                }
            }
            cell.configure(title: row.title, symbol: row.symbol ?? "", tint: .biliAccent,
                           value: row.value ?? "", actions: actions, enabled: row.enabled)
            return cell
        }
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var config = UIListContentConfiguration.valueCell()
        config.text = row.title
        config.image = row.symbol.flatMap { UIImage(systemName: $0) }
        config.imageProperties.tintColor = .biliAccent
        config.textProperties.numberOfLines = 0
        config.secondaryTextProperties.numberOfLines = 0
        config.secondaryText = row.value
        cell.isUserInteractionEnabled = row.enabled
        cell.contentView.alpha = row.enabled ? 1 : 0.5
        switch row.control {
        case .link: cell.accessoryType = .disclosureIndicator
        case .toggle(let value, let set):
            let toggle = UISwitch()
            toggle.isOn = value
            toggle.isEnabled = row.enabled
            toggle.onTintColor = .biliAccent
            toggle.accessibilityLabel = row.title
            toggle.addAction(UIAction { [weak self, weak toggle, revision] _ in
                guard let self, let toggle, !retired, revision == self.revision, row.enabled else { return }
                set(toggle.isOn)
                reload()
            }, for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .choice(let selected, _):
            config.prefersSideBySideTextAndSecondaryText = false
            if selected {
                cell.accessoryType = .checkmark
                cell.accessibilityTraits.insert(.selected)
            }
        case .destructive:
            config.textProperties.color = .systemRed
            config.imageProperties.tintColor = .systemRed
        case .text, .menu: cell.selectionStyle = .none
        }
        cell.contentConfiguration = config
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !retired, sections.indices.contains(path.section), sections[path.section].rows.indices.contains(path.row) else { return }
        let row = sections[path.section].rows[path.row]
        guard row.enabled else { return }
        switch row.control {
        case .link(.wizard):
            let wizard = SetupWizardPageController()
            wizard.onDismiss = { [weak self, weak wizard] in
                guard let self, let wizard, self.sheet.root === wizard else { return }
                self.sheet.dismiss()
            }
            sheet.present(wizard, from: self, form: false, detents: [.large()]) { [weak wizard] in
                wizard?.tearDown()
            }
        case .link(.channels):
            let editor = HomeChannelEditor()
            editor.onDone = { [weak self, weak editor] in
                guard let self, let editor, self.sheet.root === editor else { return }
                self.sheet.dismiss()
            }
            sheet.present(editor, from: self, detents: [.large()]) { [weak self] in self?.reload() }
        case .link(let target): onOpen?(target)
        case .destructive(let perform): perform()
        case .choice(_, let select): select(); reload()
        default: break
        }
    }
}
