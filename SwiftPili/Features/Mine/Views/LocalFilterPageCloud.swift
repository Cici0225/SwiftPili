import UIKit

@MainActor
final class LocalFilterPageCloud: LocalFilterPageController {
    typealias Source = BlocklistManager.AccountSource
    private let currentSource: @MainActor () -> Source?
    private let fetch: @MainActor () async throws -> [CloudDanmakuFilterRule]
    private var source: Source?
    private var generation = 0
    private var active = false
    private var loaded = false
    private var failure: String?
    private(set) var task: Task<Void, Never>?
    private(set) var rules: [CloudDanmakuFilterRule] = []
    private(set) var target: CloudFilterImportTarget = .both
    private var importable: [CloudDanmakuFilterRule] { rules.filter(\.isImportableAsKeywordRule) }
    private var isCurrent: Bool { !retired && active && source != nil && source == currentSource() }

    init(store: LocalContentFilterStore = .shared,
         currentSource: @escaping @MainActor () -> Source? = { Source.capture() },
         fetch: @escaping @MainActor () async throws -> [CloudDanmakuFilterRule] = { try await DanmakuAPI.getUserFilters() }) {
        self.currentSource = currentSource
        self.fetch = fetch
        super.init(store: store)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(LocalFilterPageCell.self, forCellReuseIdentifier: "cloud")
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(refresh), for: .valueChanged)
        refreshControl = control
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired else { return }
        active = true
        syncAccount()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLoading()
    }

    override func tearDown() {
        super.tearDown()
        stopLoading()
        source = nil
        rules = []
    }

    private func stopLoading() {
        active = false
        generation += 1
        task?.cancel()
        task = nil
        refreshControl?.endRefreshing()
    }

    func syncAccount() {
        guard active, !retired else { return }
        let current = currentSource()
        if source != current {
            generation += 1
            task?.cancel()
            task = nil
            refreshControl?.endRefreshing()
            rules = []
            loaded = false
            failure = nil
            target = .both
            source = current
        }
        if source != nil, !loaded, task == nil { refresh() }
        else { reloadRules() }
    }

    @objc func refresh() {
        guard active, !retired else { return }
        guard source == currentSource() else { syncAccount(); return }
        guard source != nil else { refreshControl?.endRefreshing(); return }
        guard task == nil else { return }
        generation += 1
        failure = nil
        task = Task { [weak self, generation, fetch] in
            guard !Task.isCancelled, self?.generation == generation else { return }
            guard self?.isCurrent == true else { self?.syncAccount(); return }
            do {
                let result = try await fetch()
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                guard self.isCurrent else { self.syncAccount(); return }
                self.rules = result
                self.loaded = true
            } catch {
                guard let self, !Task.isCancelled, self.generation == generation else { return }
                guard self.isCurrent else { self.syncAccount(); return }
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    self.failure = error.localizedDescription
                    PlayerLog.log("[ContentFilter] load cloud danmaku filters failed: \(error)")
                }
            }
            guard let self, self.generation == generation else { return }
            self.task = nil
            self.refreshControl?.endRefreshing()
            self.reloadRules()
        }
        reloadRules()
    }

    override func reloadRules() {
        guard active, !retired else { return }
        guard source == currentSource() else { syncAccount(); return }
        if rules.isEmpty {
            var config = UIContentUnavailableConfiguration.empty()
            if source == nil {
                config.image = UIImage(systemName: "person.crop.circle")
                config.text = String(localized: "Sign In Required")
            } else if task != nil {
                config = .loading()
            } else if let failure {
                config.image = UIImage(systemName: "exclamationmark.triangle")
                config.text = String(localized: "Load Failed")
                config.secondaryText = failure
                config.button = .filled()
                config.button.title = String(localized: "Retry")
                config.buttonProperties.primaryAction = UIAction { [weak self, generation] _ in
                    guard let self, self.isCurrent, self.generation == generation else { return }
                    self.refresh()
                }
            } else if loaded {
                config.text = String(localized: "No Cloud Filter Rules")
                config.image = UIImage(systemName: "icloud")
            }
            config.background = .clear()
            config.secondaryTextProperties.numberOfLines = 0
            showFeedback(config)
        } else {
            showFeedback(nil)
        }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { rules.isEmpty ? 0 : 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 2 : rules.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 ? String(localized: "Cloud Rules") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        if path.section == 0 {
            if path.row == 0 { return targetCell() }
            let count = importable.count
            let cell = valueCell(String(localized: "Import to Local Filter"), symbol: "square.and.arrow.down.on.square",
                                 value: String(count), enabled: count > 0)
            if var content = cell.contentConfiguration as? UIListContentConfiguration {
                content.textProperties.font = .preferredFont(forTextStyle: .headline)
                content.textProperties.color = .biliAccent
                content.imageProperties.tintColor = .biliAccent
                content.secondaryTextProperties.font = .monospacedDigitSystemFont(
                    ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
                cell.contentConfiguration = content
            }
            return cell
        }
        guard let cell = tableView.dequeueReusableCell(withIdentifier: "cloud", for: path) as? LocalFilterPageCell else {
            preconditionFailure("Unexpected cloud filter cell registration")
        }
        let rule = rules[path.row]
        let imported = rule.isImportableAsKeywordRule && store.hasKeywordRule(pattern: rule.filter, isRegex: rule.isRegex, in: target)
        cell.configure(rule, imported: imported) { [weak self, generation, target] in
            guard let self, self.generation == generation, self.target == target,
                  self.importRules(single: rule) > 0 else { return }
            AppNoticeCenter.shared.show(String(localized: "Imported to local filter"), style: .success)
        }
        return cell
    }

    private func targetCell() -> UITableViewCell {
        let actions = CloudFilterImportTarget.allCases.map { choice in
            let text = switch choice {
            case .comment: LocalFilterPageRoute.comment.title
            case .title: LocalFilterPageRoute.title.title
            case .both: String(localized: "Both")
            }
            return UIAction(title: text, state: choice == target ? .on : .off) { [weak self, generation] _ in
                guard let self, self.generation == generation else { return }
                self.selectTarget(choice)
            }
        }
        let cell = valueCell(String(localized: "Import Into"), value: actions.first { $0.state == .on }?.title)
        if var config = cell.contentConfiguration as? UIListContentConfiguration {
            config.secondaryTextProperties.font = .preferredFont(forTextStyle: .body)
            cell.contentConfiguration = config
        }
        cell.selectionStyle = .none
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))
        chevron.tintColor = .secondaryLabel
        cell.accessoryView = chevron
        let menu = UIButton(type: .custom)
        menu.showsMenuAsPrimaryAction = true
        menu.accessibilityLabel = String(localized: "Import Into")
        menu.accessibilityValue = actions.first { $0.state == .on }?.title
        menu.menu = UIMenu(options: .singleSelection, children: actions)
        menu.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        menu.frame = cell.bounds
        cell.isAccessibilityElement = false
        cell.contentView.accessibilityElementsHidden = true
        cell.addSubview(menu)
        return cell
    }

    func selectTarget(_ value: CloudFilterImportTarget) {
        guard isCurrent, target != value else { return }
        target = value
        reloadRules()
    }

    func importRules(single rule: CloudDanmakuFilterRule? = nil) -> Int {
        guard isCurrent else { return 0 }
        if let rule {
            guard rule.isImportableAsKeywordRule, rules.contains(rule) else { return 0 }
            return store.importCloudDanmakuFilters([rule], target: target)
        }
        return store.importCloudDanmakuFilters(importable, target: target)
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard path == IndexPath(row: 1, section: 0), isCurrent, !importable.isEmpty else { return }
        showImportCount(importRules(), empty: String(localized: "All cloud rules already exist in local filter"))
    }
}
