import UIKit

@MainActor
final class MyBangumiPageController: UIViewController, UIKitCollectionControllable, UITableViewDataSource, UITableViewDelegate, ZoomTransitionSourceProviding {
    private let zoomRegistry = ZoomSourceRegistry<Int>()

    func zoomTransitionSourceView(for token: UUID) -> UIView? {
        zoomRegistry.resolve(token: token) { [weak self] seasonID in
            guard let self, let row = rows.firstIndex(where: { $0.seasonId == seasonID }),
                  let cell = table.cellForRow(at: IndexPath(row: row, section: 0)) else { return nil }
            return (cell as? ZoomCoverCellProviding)?.zoomCoverView ?? cell.contentView
        }
    }
    private let model: MyBangumiViewModel
    private let jump: BangumiEpisodeJumpRequest
    private let navigate: (Route) -> Void
    private let categories = PillBarView<BangumiFollowCategory>()
    private lazy var categoryHeight = categories.heightAnchor.constraint(equalToConstant: 44)
    private let filters = PillBarView<MyBangumiStatusFilter>()
    private lazy var filterHeight = filters.heightAnchor.constraint(equalToConstant: UnifiedFilterBarMetrics.barHeight)
    private let table = UITableView(frame: .zero, style: .plain)
    private let refresh = UIRefreshControl()
    private let feedback = UIContentUnavailableView(configuration: UIContentUnavailableConfiguration.loading())
    private let footer = MineFeedFooterView(frame: .zero)
    private var rows: [MyBangumiViewModel.Item] = []
    private(set) var loadTask: Task<Void, Never>?
    private var closed = false
    private var bottomInset: CGFloat = 0
    private lazy var tableLeading = table.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor)
    private lazy var tableTrailing = table.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
    private var pageMargin = AppSpacing.inset

    init(model: MyBangumiViewModel, jump: BangumiEpisodeJumpRequest = .shared, navigate: @escaping (Route) -> Void) {
        self.model = model
        self.jump = jump
        self.navigate = navigate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        categories.accessibilityLabel = String(localized: "Category")
        view.trackDivisionLayout()
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.allowsSelection = false
        table.estimatedRowHeight = 140
        table.rowHeight = UITableView.automaticDimension
        table.contentInset.top = 2
        table.contentInsetAdjustmentBehavior = .never
        table.register(MyBangumiCell.self, forCellReuseIdentifier: MyBangumiCell.reuseID)
        table.dataSource = self
        table.delegate = self
        refresh.addAction(UIAction { [weak self] _ in self?.reload(force: true) }, for: .valueChanged)
        table.refreshControl = refresh
        for child in [categories, filters, table, feedback] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            categories.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            categories.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            categories.topAnchor.constraint(equalTo: safe.topAnchor),
            categoryHeight,
            filters.topAnchor.constraint(equalTo: categories.bottomAnchor),
            filters.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            filters.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            filterHeight,
            table.topAnchor.constraint(equalTo: filters.bottomAnchor, constant: 4),
            tableLeading, tableTrailing,
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            feedback.topAnchor.constraint(equalTo: table.topAnchor),
            feedback.leadingAnchor.constraint(equalTo: table.leadingAnchor),
            feedback.trailingAnchor.constraint(equalTo: table.trailingAnchor),
            feedback.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
        model.onChange = { [weak self] in self?.render() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (page: MyBangumiPageController, _) in page.configureFilters()
        }
        configureFilters()
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if loadTask == nil { reload(force: false) }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let margin = FeedColumnPolicy.feedMargin(for: view.safeAreaLayoutGuide.layoutFrame.width,
                                                 divided: view.activeVerticalDivision != nil)
        guard !closed, pageMargin != margin else { return }
        pageMargin = margin
        // The row owns the base inset even when measured outside this table.
        tableLeading.constant = margin - AppSpacing.inset
        tableTrailing.constant = -tableLeading.constant
        configureFilters()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let inset = max(bottomInset, view.safeAreaInsets.bottom)
        if table.contentInset.bottom != inset + 2 {
            table.contentInset.bottom = inset + 2
            table.verticalScrollIndicatorInsets.bottom = inset
        }
        if !rows.isEmpty, footerState != .none { sizeFooter() }
    }

    func applyHostEnvironment(_ environment: UIKitHostEnvironment) {
        bottomInset = environment.bottomSafeAreaInset
        table.scrollsToTop = environment.isActive && environment.isTabSelected
        viewIfLoaded?.setNeedsLayout()
    }

    func tearDown() {
        closed = true
        loadTask?.cancel()
        loadTask = nil
        model.onChange = nil
        refresh.endRefreshing()
        table.delegate = nil
        table.dataSource = nil
    }

    private func configureFilters() {
        categories.configure(
            entries: BangumiFollowCategory.allCases.map { .init(id: $0, title: $0.label) },
            selection: model.category, style: .sectionTabs, horizontalInset: pageMargin, verticalInset: 0
        ) { [weak self] category in
            guard let self else { return }
            select(category: category, filter: model.statusFilter)
        }
        categoryHeight.constant = categories.intrinsicBarHeight(for: .sectionTabs, verticalInset: 0, compatibleWith: traitCollection)
        filters.configure(
            entries: MyBangumiStatusFilter.allCases.map { .init(id: $0, title: $0.label) },
            selection: model.statusFilter, style: .filterChip, horizontalInset: pageMargin
        ) { [weak self] filter in
            guard let self, filter != model.statusFilter else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            select(category: model.category, filter: filter)
        }
        filterHeight.constant = max(UnifiedFilterBarMetrics.barHeight, filters.intrinsicBarHeight(for: .filterChip, verticalInset: 2))
    }

    func select(category: BangumiFollowCategory, filter: MyBangumiStatusFilter) {
        guard !closed, model.isCurrent(), category != model.category || filter != model.statusFilter else { return }
        model.select(category: category, filter: filter)
        configureFilters()
        refresh.endRefreshing()
        table.setContentOffset(CGPoint(x: 0, y: -table.contentInset.top), animated: false)
        reload(force: true)
    }

    private func reload(force: Bool) {
        guard !closed else { return }
        loadTask?.cancel()
        loadTask = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            await model.loadInitial(force: force)
            guard !Task.isCancelled else { return }
            self?.refresh.endRefreshing()
            self?.loadTask = nil
        }
    }

    private func loadMore(near item: MyBangumiViewModel.Item? = nil) {
        guard !closed, loadTask == nil, model.hasMore else { return }
        loadTask = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            if let item { await model.loadMoreIfNeeded(currentItem: item) }
            else { await model.loadMore() }
            if !Task.isCancelled { self?.loadTask = nil }
        }
    }

    private func retry() {
        if model.failedPage == 1 { reload(force: true) }
        else { loadMore() }
    }

    private func render() {
        guard !closed, model.isCurrent() else { return }
        if rows != model.items {
            let old = rows
            let count = old.count
            let appending = count > 0 && model.items.count > count && model.items.starts(with: old)
            // Read before `rows` changes, so the table holds the old rows the batch update starts from.
            let tableHoldsOld = table.numberOfSections == 1 && table.numberOfRows(inSection: 0) == count
            let next = model.items
            if !tableHoldsOld {
                rows = next
                table.reloadData()
            } else if appending {
                UIView.performWithoutAnimation {
                    table.performBatchUpdates {
                        self.rows = next
                        self.table.insertRows(at: (count..<next.count).map { IndexPath(row: $0, section: 0) }, with: .none)
                    }
                }
            } else if count == next.count, zip(old, next).allSatisfy({ $0.seasonId == $1.seasonId }) {
                rows = next
                // Same titles in the same order: a status edit only touches its own row.
                let edited = rows.indices.filter { old[$0] != rows[$0] }.map { IndexPath(row: $0, section: 0) }
                UIView.performWithoutAnimation { table.reconfigureRows(at: edited) }
            } else {
                rows = next
                table.reloadData()
            }
        }
        feedback.isHidden = !rows.isEmpty
        if rows.isEmpty {
            table.tableFooterView = nil
            feedback.configuration = feedbackConfiguration()
            feedback.tintColor = .biliAccent
        } else if footerState == .none {
            table.tableFooterView = nil
        } else {
            footer.configure(state: footerState) { [weak self] in self?.retry() }
            sizeFooter()
        }
    }

    var footerState: MineFeedFooterState {
        if model.isLoadingMore { return .loading }
        if let error = model.error { return .error(message: error, retryTitle: String(localized: "Retry")) }
        if model.hasMore && !model.isLoading { return .more(title: String(localized: "Load More")) }
        return .none
    }

    private func sizeFooter() {
        let width = table.bounds.width
        guard width > 0 else { return }
        let size = footer.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                 withHorizontalFittingPriority: .required,
                                                 verticalFittingPriority: .fittingSizeLevel)
        let target = CGSize(width: width, height: ceil(size.height))
        guard table.tableFooterView == nil || footer.frame.size != target else { return }
        footer.frame.size = target
        table.tableFooterView = footer
    }

    func feedbackConfiguration() -> UIContentUnavailableConfiguration {
        if model.awaitingInitialLoad || model.isLoading || model.isLoadingMore { return .loading() }
        var config = UIContentUnavailableConfiguration.empty()
        if let error = model.error {
            config.image = UIImage(systemName: "exclamationmark.triangle")
            config.text = String(localized: "Failed to Load")
            config.secondaryText = error
            config.button = .filled()
            config.button.title = String(localized: "Retry")
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.retry() }
        } else {
            config.image = UIImage(systemName: "play.square.stack")
            config.text = String(localized: "No Followed Titles")
            config.secondaryText = String(localized: "Titles you chase will appear here.")
        }
        return config
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard rows.indices.contains(indexPath.row), indexPath.row >= rows.count - 5, model.error == nil else { return }
        loadMore(near: rows[indexPath.row])
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: MyBangumiCell.reuseID, for: indexPath)
        let item = rows[indexPath.row]
        (cell as? MyBangumiCell)?.configure(item, menu: menu(for: item)) { [weak self] in
            self?.openSeason(item)
        }
        return cell
    }

    private func canUse(_ item: MyBangumiViewModel.Item) -> Bool {
        !closed && model.isCurrent() && model.items.contains(item)
    }

    func openSeason(_ item: MyBangumiViewModel.Item) {
        guard canUse(item) else { return }
        if let episode = item.lastEpId, episode > 0 {
            jump.request(seasonId: item.seasonId, episodeId: episode)
        } else {
            jump.clear()
        }
        let zoom = RouteZoomSource(id: zoomRegistry.register(key: item.seasonId))
        navigate(.bangumiDetail(item.seasonId, zoom: zoom))
    }

    func menu(for item: MyBangumiViewModel.Item) -> UIMenu {
        let actions = BangumiFollowStatus.allCases.map { status in
            UIAction(title: status.label, image: UIImage(systemName: status.systemImage),
                     state: status.rawValue == item.followStatus ? .on : .off) { [weak self] _ in
                Task { [weak self] in
                    guard let self, canUse(item) else { return }
                    await model.updateStatus(for: item, to: status)
                }
            }
        }
        let unfollow = UIAction(title: String(localized: "Unfollow"), image: UIImage(systemName: "heart.slash"),
                                attributes: .destructive) { [weak self] _ in
            Task { [weak self] in
                guard let self, canUse(item) else { return }
                await model.unfollow(item)
            }
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: actions), unfollow])
    }
}
