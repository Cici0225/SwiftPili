import Observation
import UIKit

@MainActor
final class SettingsHubPageController: UITableViewController, UISearchBarDelegate {
    private var state = SettingsHubPageState()
    private let searchBar = UISearchBar()
    private var summary = SettingsHubSummary()
    private var summaries: [SettingsHubPageState.Row: String] = [:]
    private var cacheTask: Task<Void, Never>?
    private weak var cacheConfirmation: UIAlertController?
    private var clearingCache = false
    private var observing = false
    private var retired = false
    private let pages = NSHashTable<SettingsStackPage>.weakObjects()
    private var openUser: ((Int) -> Void)?
    private var openVideo: ((VideoRouteTarget) -> Void)?
    private var openLink: ((URL) -> Void)?
    private var accounts = AccountManager.shared
    private var auth = AuthManager.shared
    var onNavigate: ((SettingsHubDestination) -> Void)?
    private var visibleDetail: SettingsHubDestination?

    func highlightDetail(_ destination: SettingsHubDestination?) {
        guard visibleDetail != destination else { return }
        let layoutChanged = (visibleDetail == nil) != (destination == nil)
        visibleDetail = destination
        if layoutChanged {
            tableView.reloadData()
        } else if let paths = tableView.indexPathsForVisibleRows {
            tableView.reconfigureRows(at: paths)
        }
    }

    func updateRoutes(openUser: @escaping (Int) -> Void, openVideo: @escaping (VideoRouteTarget) -> Void,
                      openLink: @escaping (URL) -> Void, accounts: AccountManager, auth: AuthManager) {
        guard !retired else { return }
        self.openUser = openUser
        self.openVideo = openVideo
        self.openLink = openLink
        self.accounts = accounts
        self.auth = auth
    }

    func searchable(placeholder: String) -> Self {
        searchBar.placeholder = placeholder
        return self
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .systemGroupedBackground
        tableView.keyboardDismissMode = .onDrag
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "setting")
        SettingsHubMenuCell.register(in: tableView)
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.sizeToFit()
        tableView.tableHeaderView = searchBar
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: SettingsHubPageController, _) in
            page.tableView.reloadData()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(defaultsChanged),
            name: UserDefaults.didChangeNotification, object: UserDefaults.standard
        )
        refreshSummaries()
        didRunInitialSummaries = true
    }

    private var didRunInitialSummaries = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired else { return }
        if didRunInitialSummaries {
            didRunInitialSummaries = false
        } else {
            refreshSummaries()
        }
        refreshCache()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !clearingCache { cacheTask?.cancel() }
    }

    func tearDown() {
        guard !retired else { return }
        retired = true
        for page in pages.allObjects { page.tearDown() }
        openUser = nil
        openVideo = nil
        openLink = nil
        NotificationCenter.default.removeObserver(self)
        cacheTask?.cancel()
        cacheConfirmation?.dismiss(animated: false)
        onNavigate = nil
        searchBar.delegate = nil
    }

    @objc nonisolated private func defaultsChanged() {
        Task { @MainActor [weak self] in
            guard let self, viewIfLoaded?.window != nil else { return }
            refreshSummaries()
        }
    }

    private func refreshSummaries() {
        guard !retired else { return }
        let previous = summaries
        // Only re-arm observation after its one-shot callback, not on every defaults change.
        if observing {
            readSummaries()
        } else {
            observing = true
            withObservationTracking {
                readSummaries()
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.observing = false
                    if self.viewIfLoaded?.window != nil { self.refreshSummaries() }
                }
            }
        }
        guard state.query.isEmpty, previous != summaries else { return }
        let changed = (tableView.indexPathsForVisibleRows ?? []).filter { path in
            let row = state.sections[path.section].rows[path.row]
            return previous[row] != summaries[row]
        }
        if !changed.isEmpty { tableView.reconfigureRows(at: changed) }
    }

    private func readSummaries() {
        tableView.tintColor = .biliAccent
        summaries[.appearance] = SettingsHubSummary.appearanceLabel(summary.appearanceMode)
        summaries[.quality] = summary.defaultQualitySummary
        summaries[.clearCache] = clearingCache ? nil : summary.cacheSize
        for category in SettingsCategory.allCases {
            summaries[.category(category)] = summary.categorySummary(for: category)
        }
    }

    private func refreshCache(clear: Bool = false) {
        guard !retired, !clearingCache else { return }
        cacheTask?.cancel()
        clearingCache = clear
        if clear {
            summary.cacheSize = "…"
            refreshSummaries()
        }
        cacheTask = Task { [weak self] in
            if clear { await CacheManager.clearAll() }
            guard !Task.isCancelled else { return }
            let bytes = await CacheManager.currentDiskUsage()
            guard !Task.isCancelled, let self else { return }
            self.clearingCache = false
            self.summary.cacheSize = CacheManager.format(bytes)
            self.refreshSummaries()
        }
    }

    private func confirmClearCache(at indexPath: IndexPath) {
        guard !clearingCache, presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: String(localized: "Clear all cached images and data?"), message: nil, preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: String(localized: "Clear Cache"), style: .destructive) { [weak self] _ in
            self?.refreshCache(clear: true)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = tableView
        alert.popoverPresentationController?.sourceRect = tableView.rectForRow(at: indexPath)
        cacheConfirmation = alert
        present(alert, animated: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        state.search(searchText)
        if state.sections.isEmpty {
            var empty = UIContentUnavailableConfigurationState(traitCollection: traitCollection)
            empty.searchText = state.query
            let configuration = UIContentUnavailableConfiguration.search().updated(for: empty)
            tableView.backgroundView = UIContentUnavailableView(configuration: configuration)
        } else {
            tableView.backgroundView = nil
        }
        tableView.reloadData()
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(true, animated: true)
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchBar.text = ""
        self.searchBar(searchBar, textDidChange: "")
        searchBar.resignFirstResponder()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { state.sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        state.sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        state.sections[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = state.sections[indexPath.section].rows[indexPath.row]
        if row == .appearance {
            let cell = SettingsHubMenuCell.dequeue(from: tableView, at: indexPath)
            let mode = summary.appearanceMode
            let actions = AppearanceMode.allCases.map { choice in
                UIAction(title: SettingsHubSummary.appearanceLabel(choice), image: UIImage(systemName: choice.icon),
                         state: choice == mode ? .on : .off) { [weak self] _ in
                    guard let self, !retired else { return }
                    UserDefaults.standard.set(choice.rawValue, forKey: AppearanceMode.storageKey)
                    refreshSummaries()
                }
            }
            cell.configure(title: String(localized: "Appearance"), symbol: mode.icon, tint: .systemIndigo,
                           value: SettingsHubSummary.appearanceLabel(mode), actions: actions)
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "setting", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 1
        let enabled = row != .clearCache || !clearingCache
        cell.accessoryType = row.destination == nil || visibleDetail != nil ? .none : .disclosureIndicator
        cell.isUserInteractionEnabled = enabled
        cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        switch row {
        case .appearance: break
        case .quality:
            content.text = String(localized: "Default Video Quality")
            content.secondaryText = summaries[row]
            content.image = UIImage(systemName: "sparkles.rectangle.stack")
            content.imageProperties.tintColor = .systemBlue
        case .clearCache:
            content = .valueCell()
            content.text = String(localized: "Clear Cache")
            content.secondaryText = summary.cacheSize
            content.image = UIImage(systemName: "trash")
            content.imageProperties.tintColor = .systemRed
            content.textProperties.color = enabled ? .label : .secondaryLabel
        case .category(let category):
            content.text = category.localizedTitle
            content.secondaryText = summaries[row]
            content.secondaryTextProperties.numberOfLines = 2
            content.image = UIImage(systemName: category.symbol)
            content.imageProperties.tintColor = category.iconTint
        case .result(let entry):
            content.text = entry.localizedTitle
            content.secondaryText = entry.categoryBreadcrumb
            content.image = UIImage(systemName: entry.symbol)
            content.imageProperties.tintColor = entry.category.iconTint
        }
        if let visibleDetail, state.query.isEmpty, let destination = row.destination {
            let active = destination == visibleDetail
            content.secondaryText = nil
            content.textProperties.font = UIKitFeedFont.systemFont(
                textStyle: .body, weight: active ? .semibold : .regular, traitCollection: traitCollection
            )
            content.imageProperties.tintColor = active ? .biliAccent : .secondaryLabel
            var background = UIBackgroundConfiguration.listCell()
            if active {
                background.backgroundColor = UIColor.biliAccent.withAlphaComponent(0.12)
                content.textProperties.color = .label
                cell.accessibilityTraits.insert(.selected)
            }
            cell.backgroundConfiguration = background
        } else {
            cell.backgroundConfiguration = .listCell()
        }
        content.textProperties.numberOfLines = 0
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            content.secondaryTextProperties.numberOfLines = 0
            content.textToSecondaryTextVerticalPadding = AppSpacing.xs
        }
        content.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 0)
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !retired, state.sections.indices.contains(indexPath.section),
              state.sections[indexPath.section].rows.indices.contains(indexPath.row) else { return }
        tableView.deselectRow(at: indexPath, animated: true)
        searchBar.resignFirstResponder()
        let row = state.sections[indexPath.section].rows[indexPath.row]
        if let route = row.destination {
            if let onNavigate { onNavigate(route) }
            else { open(route) }
        } else if row == .clearCache {
            guard navigationController == nil || activeNavigation(from: self) != nil else { return }
            confirmClearCache(at: indexPath)
        }
    }
}

@MainActor
private protocol SettingsLeafController: UITableViewController {
    func tearDown()
}

extension FeedGridSettingsController: SettingsLeafController {}
extension SettingsCategoryController: SettingsLeafController {}
extension ColorSettingsPageController: SettingsLeafController {}
extension SponsorBlockSettingsPageController: SettingsLeafController {}
extension CommentCheckPageController: SettingsLeafController {}
extension ExperimentalSettingsPageController: SettingsLeafController {}
extension DanmakuGlobalPageController: SettingsLeafController {}
extension LocalFilterPageController: SettingsLeafController {}
extension CommentAIFilterPageController: SettingsLeafController {}
extension BlockedUsersPageController: SettingsLeafController {}
extension CDNSettingsPageController: SettingsLeafController {}
extension SettingsBackupPageController: SettingsLeafController {}
extension AboutPageController: SettingsLeafController {}
extension PlayerSettingsFormController: SettingsLeafController {
    fileprivate func tearDown() { detach() }
}
extension CDNProviderPriorityController: SettingsLeafController {
    fileprivate func tearDown() {}
}
extension HangReportPageController: SettingsLeafController {
    fileprivate func tearDown() {}
}

// The stack owns the readable column and back item. A covered page stays live until an actual pop.
@MainActor
private final class SettingsStackPage: UIViewController {
    private(set) var content: any SettingsLeafController
    private var retired = false
    var refresh: (() -> Void)?
    var loadTask: Task<Void, Never>?

    init(_ content: any SettingsLeafController, title: String) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard !retired else { return }
        view.backgroundColor = .systemGroupedBackground
        view.clipsToBounds = true
        updateBottomClearance()
        mount()
        observe()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBottomClearance()
    }

    private func updateBottomClearance() {
        let next: CGFloat = (content is HangReportPageController)
            ? 0
            : SettingsScaffoldingMetrics.bottomClearance(for: traitCollection)
        if additionalSafeAreaInsets.bottom != next {
            additionalSafeAreaInsets.bottom = next
        }
    }

    private func mount() {
        addChild(content)
        let column = content.view!
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        let safe = view.safeAreaLayoutGuide
        let fill = column.widthAnchor.constraint(equalTo: safe.widthAnchor)
        let inPadDetail = traitCollection.userInterfaceIdiom == .pad && navigationController?.parent is MinePageSettingsContainer
        if !(content is HangReportPageController) && !inPadDetail {
            fill.priority = .defaultHigh
            column.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.form).isActive = true
        }
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor), fill,
            column.topAnchor.constraint(equalTo: view.topAnchor),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        content.didMove(toParent: self)
    }

    func replaceBlockedUsers(with page: BlockedUsersPageController) {
        content.tearDown()
        content.willMove(toParent: nil)
        content.view.removeFromSuperview()
        content.removeFromParent()
        content = page
        mount()
    }

    private func observe() {
        guard !retired else { return }
        withObservationTracking {
            view.tintColor = .biliAccent
            refresh?()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { tearDown() }
    }

    func tearDown() {
        guard !retired else { return }
        retired = true
        loadTask?.cancel()
        refresh = nil
        navigationItem.rightBarButtonItems = nil
        content.tearDown()
    }
}

extension SettingsHubPageController {
    func makeCategoryPage(_ route: SettingsHubDestination) -> UIViewController {
        let screen: SettingsScreen = switch route {
        case .quality: .quickQuality
        case .category(let category): .category(category)
        }
        let page = makeCategoryStackPage(screen)
        pages.add(page)
        return page
    }

    func open(_ route: SettingsHubDestination) {
        guard let nav = activeNavigation(from: self) else { return }
        switch route {
        case .quality: pushCategory(.quickQuality, on: nav)
        case .category(let category): pushCategory(.category(category), on: nav)
        }
    }
}

private extension SettingsHubPageController {
    func activeNavigation(from source: UIViewController) -> UINavigationController? {
        guard !retired, let owner = libraryNavigationOwner, let outer = owner.navigationController,
              let top = source.libraryNavigationOwner, let nav = top.navigationController,
              nav.topViewController === top,
              !top.isMovingFromParent, !nav.isBeingDismissed, nav.transitionCoordinator == nil,
              nav.presentedViewController == nil, top.presentedViewController == nil else { return nil }
        if nav !== outer {
            guard nav.parent === owner, outer.topViewController === owner,
                  nav.viewIfLoaded?.isHidden == false, outer.transitionCoordinator == nil,
                  outer.presentedViewController == nil, !outer.isBeingDismissed else { return nil }
        }
        if source !== self {
            guard let page = top as? SettingsStackPage, pages.contains(page), page.content === source else { return nil }
        }
        return nav
    }

    func push(_ page: SettingsStackPage, on nav: UINavigationController) {
        pages.add(page)
        nav.pushViewController(page, animated: nav.viewIfLoaded?.window != nil)
    }

    private func makeCategoryStackPage(_ screen: SettingsScreen) -> SettingsStackPage {
        let category = SettingsCategoryController(screen: screen)
        switch screen {
        case .picker: break
        case .quickQuality, .category:
            category.onOpen = { [weak self, weak category] detail in
                guard let self, let category, let nav = activeNavigation(from: category) else { return }
                open(detail, on: nav)
            }
        }
        return SettingsStackPage(category, title: screen.title)
    }

    private func pushCategory(_ screen: SettingsScreen, on nav: UINavigationController) {
        push(makeCategoryStackPage(screen), on: nav)
    }

    func open(_ detail: SettingsDetail, on nav: UINavigationController) {
        let experiments = ExperimentalSettingsStore.shared
        let page: SettingsStackPage
        switch detail {
        case .quality(let preference):
            pushCategory(.picker(preference), on: nav)
            return
        case .colors:
            page = SettingsStackPage(ColorSettingsPageController(), title: String(localized: "Color"))
        case .equalizer:
            guard let access = experiments.captureAccess(.equalizer) else { return }
            let form = PlayerSettingsFormController()
            page = SettingsStackPage(form, title: String(localized: "Equalizer"))
            page.refresh = {
                _ = experiments.isCurrentAccess(access)
                form.configure(PlayerFormSection.equalizer(player: .shared, access: access), overlay: false) {
                    experiments.isCurrentAccess(access)
                }
            }
        case .enhancement:
            guard let access = experiments.captureAccess(.videoEnhancement) else { return }
            page = SettingsStackPage(VideoEnhancementSettingsPageController(access: access),
                                     title: String(localized: "Video Enhancement"))
        case .danmaku:
            let danmaku = DanmakuGlobalPageController()
            page = SettingsStackPage(danmaku, title: String(localized: "Danmaku"))
            page.refresh = {
                if danmaku.cloud.source != BlocklistManager.AccountSource.capture() { danmaku.syncAccount() }
            }
        case .subtitles:
            let form = PlayerSettingsFormController()
            page = SettingsStackPage(form, title: String(localized: "Subtitles"))
            page.refresh = {
                form.configure(PlayerFormSection.subtitleDefaults(player: .shared), overlay: false) { true }
            }
        case .sponsorBlock:
            page = SettingsStackPage(SponsorBlockSettingsPageController(store: SponsorBlockManager.shared),
                                     title: String(localized: "SponsorBlock"))
        case .localFilter:
            page = localFilter()
        case .aiFilter:
            page = aiFilter()
        case .commentCheck:
            guard let access = experiments.captureAccess(.commentTools) else { return }
            page = SettingsStackPage(CommentCheckPageController(access: access), title: String(localized: "Comment Check"))
        case .blocked:
            page = blockedUsers()
        case .cdn:
            let cdn = CDNSettingsPageController()
            page = SettingsStackPage(cdn, title: String(localized: "CDN Settings"))
            cdn.onOpenPriority = { [weak self, weak cdn] in
                guard let self, let cdn, let nav = activeNavigation(from: cdn) else { return }
                push(providerPriority(), on: nav)
            }
        case .reports:
            page = reports()
        case .experiments:
            page = SettingsStackPage(ExperimentalSettingsPageController(style: .insetGrouped),
                                     title: String(localized: "Experimental Features"))
        case .backup:
            let backup = SettingsBackupPageController(style: .insetGrouped)
            page = SettingsStackPage(backup, title: String(localized: "Settings Backup & Restore"))
            page.refresh = { backup.updateAccount(AccountManager.shared.identityRevision) }
        case .about:
            let about = AboutPageController()
            page = SettingsStackPage(about, title: String(localized: "About"))
            about.openLink = { [weak self, weak about] url in
                guard let self, let about, activeNavigation(from: about) != nil else { return }
                openLink?(url)
            }
        case .gridLayout:
            page = SettingsStackPage(FeedGridSettingsController(style: .insetGrouped), title: String(localized: "Grid Columns"))
        case .channels, .wizard:
            // SettingsCategoryController owns these sheets and their dismissal.
            return
        }
        push(page, on: nav)
    }
}

private extension SettingsHubPageController {
    func blockedList() -> BlockedUsersPageController {
        let list = BlockedUsersPageController()
        list.openUser = { [weak self, weak list] mid in
            guard let self, let list, activeNavigation(from: list) != nil else { return }
            openUser?(mid)
        }
        return list
    }

    func blockedUsers() -> SettingsStackPage {
        let page = SettingsStackPage(blockedList(), title: String(localized: "Blocked Users"))
        var revision = accounts.identityRevision
        var session = auth.sessionGeneration
        page.refresh = { [weak self, weak page] in
            guard let self, let page else { return }
            let nextRevision = accounts.identityRevision
            let nextSession = auth.sessionGeneration
            _ = auth.isLoggedIn
            guard revision != nextRevision || session != nextSession else { return }
            revision = nextRevision
            session = nextSession
            page.replaceBlockedUsers(with: blockedList())
        }
        return page
    }

    func aiFilter() -> SettingsStackPage {
        let filter = CommentAIFilterPageController(state: .init(screen: .settings, access: nil))
        filter.open = { [weak self, weak filter] screen, receipt in
            guard let self, let filter, let nav = activeNavigation(from: filter), screen != .settings,
                  receipt.feature == .aiCommentFilter, ExperimentalSettingsStore.shared.isCurrentAccess(receipt) else { return }
            let detail = CommentAIFilterPageController(state: .init(screen: screen, access: receipt))
            push(SettingsStackPage(detail, title: screen.title), on: nav)
        }
        return SettingsStackPage(filter, title: CommentAIFilterScreen.settings.title)
    }

    func localFilter() -> SettingsStackPage {
        let filter = LocalFilterPageSettings()
        filter.open = { [weak self, weak filter] route in
            guard let self, let filter, let nav = activeNavigation(from: filter) else { return }
            switch route {
            case .settings: return
            case .cloud:
                let cloud = LocalFilterPageCloud()
                let page = SettingsStackPage(cloud, title: route.title)
                page.refresh = {
                    _ = BlocklistManager.AccountSource.capture()
                    cloud.syncAccount()
                }
                push(page, on: nav)
            case .ups, .videos, .title, .comment:
                push(rules(route), on: nav)
            }
        }
        return SettingsStackPage(filter, title: LocalFilterPageRoute.settings.title)
    }

    func rules(_ route: LocalFilterPageRoute) -> SettingsStackPage {
        let rules = LocalFilterPageRules(route: route)
        let page = SettingsStackPage(rules, title: route.title)
        rules.openUP = { [weak self, weak rules] mid in
            guard let self, let rules, activeNavigation(from: rules) != nil else { return }
            openUser?(mid)
        }
        rules.openVideo = { [weak self, weak rules] target in
            guard let self, let rules, activeNavigation(from: rules) != nil else { return }
            openVideo?(target)
        }
        if route == .ups {
            var request = 0
            let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self, weak rules] _ in
                guard let self, let rules, activeNavigation(from: rules) != nil else { return }
                request += 1
                rules.handleAddRequest(request)
            })
            add.accessibilityLabel = String(localized: "Add UP by UID")
            page.navigationItem.rightBarButtonItem = add
        }
        return page
    }

    func providerPriority() -> SettingsStackPage {
        let state = CDNProviderPriorityState()
        let list = CDNProviderPriorityController(priority: state)
        let page = SettingsStackPage(list, title: String(localized: "Provider Priority"))
        let reset = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Reset")) { [weak self, weak list] _ in
            guard let self, let list, activeNavigation(from: list) != nil else { return }
            state.reset()
        })
        page.navigationItem.rightBarButtonItem = reset
        page.refresh = { reset.isEnabled = state.canReset }
        return page
    }

    func reports() -> SettingsStackPage {
        let state = HangReportPageState()
        let list = HangReportPageController(style: .plain)
        let page = SettingsStackPage(list, title: String(localized: "App Reports"))
        let copy = UIBarButtonItem(primaryAction: UIAction { [weak self, weak list] _ in
            guard let self, let list, activeNavigation(from: list) != nil else { return }
            state.copyAll { UIPasteboard.general.string = $0 }
        })
        let refresh = UIBarButtonItem(systemItem: .refresh, primaryAction: UIAction { [weak self, weak list] _ in
            guard let self, let list, activeNavigation(from: list) != nil else { return }
            state.refresh()
        })
        page.navigationItem.rightBarButtonItems = [refresh, copy]
        var loaded: Int?
        page.refresh = { [weak page] in
            guard let page else { return }
            list.display(state.entries)
            copy.isEnabled = !state.entries.isEmpty
            copy.image = UIImage(systemName: state.copied ? "checkmark" : "doc.on.doc")
            copy.accessibilityLabel = state.copied ? String(localized: "Copied") : String(localized: "Copy All")
            guard loaded != state.revision else { return }
            loaded = state.revision
            page.loadTask?.cancel()
            page.loadTask = Task { await state.load() }
        }
        return page
    }
}

private extension SettingsCategory {
    var iconTint: UIColor {
        switch self {
        case .appearanceLayout: .systemIndigo
        case .playbackBehavior: .systemBlue
        case .overlaysHub: .systemTeal
        case .avHaptics: .systemPurple
        case .communityPrivacy: .systemOrange
        case .networkStorage: .systemGreen
        case .diagnosticsAbout: .systemGray
        }
    }
}

final class SettingsHubMenuCell: UITableViewCell {
    private let button = UIButton(type: .system)
    private let content = UIListContentView(configuration: .valueCell())
    private static let identifier = "SettingsHubMenuCell"

    static func register(in table: UITableView) {
        table.register(SettingsHubMenuCell.self, forCellReuseIdentifier: identifier)
    }

    static func dequeue(from table: UITableView, at path: IndexPath) -> SettingsHubMenuCell {
        guard let cell = table.dequeueReusableCell(withIdentifier: identifier, for: path) as? SettingsHubMenuCell else {
            preconditionFailure("Unexpected settings menu cell registration")
        }
        return cell
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        isAccessibilityElement = false
        content.accessibilityElementsHidden = true
        button.showsMenuAsPrimaryAction = true
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down"))
        chevron.tintColor = .secondaryLabel
        accessoryView = chevron
        for view in [content, button] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: contentView.topAnchor),
                view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(
        title: String, symbol: String, tint: UIColor, value: String, actions: [UIAction], enabled: Bool = true
    ) {
        var config = UIListContentConfiguration.valueCell()
        config.text = title
        config.textProperties.numberOfLines = 0
        config.image = UIImage(systemName: symbol)
        config.imageProperties.tintColor = tint
        config.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 0)
        config.secondaryText = value
        content.configuration = config
        content.alpha = enabled ? 1 : 0.5
        button.accessibilityLabel = title
        button.accessibilityValue = value
        button.isEnabled = enabled
        button.menu = UIMenu(options: .singleSelection, children: actions)
    }
}
