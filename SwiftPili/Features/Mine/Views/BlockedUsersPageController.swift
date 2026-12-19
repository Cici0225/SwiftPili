import Observation
import UIKit

@MainActor
final class BlockedUsersPageController: UITableViewController {
    var openUser: ((Int) -> Void)?
    private let model: BlockedUsersListModel
    private var rows: [BlacklistResult.BlockedUser] = []
    private var footer: MineFeedFooterState = .none
    private var footerFailure: BlockedUsersListModel.LoadFailure?
    private var rowsBusy = false
    private var identity: BlockedUsersListModel.LoadIdentity?
    private var lastAutoLoadMID: Int?
    private var isActive = false
    private var tornDown = false
    private var cacheTask: Task<Void, Never>?
    private(set) var loadTask: Task<Void, Never>?
    private weak var errorAlert: UIAlertController?

    init(model: BlockedUsersListModel = BlockedUsersListModel()) {
        self.model = model
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.alwaysBounceVertical = true
        tableView.register(BlockedUsersCell.self, forCellReuseIdentifier: "user")
        tableView.register(BlockedUsersFooterCell.self, forCellReuseIdentifier: "footer")
        let control = UIRefreshControl()
        control.addTarget(self, action: #selector(refresh), for: .valueChanged)
        refreshControl = control
        observePage()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !isActive, !tornDown else { return }
        isActive = true
        updateIdentity(model.loadIdentity)
        cacheTask = Task { [model] in await model.loadBlocklistIfNeeded() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentErrorIfNeeded()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLoading()
    }

    private func stopLoading() {
        isActive = false
        identity = nil
        cacheTask?.cancel()
        cacheTask = nil
        loadTask?.cancel()
        loadTask = nil
        refreshControl?.endRefreshing()
    }

    func tearDown() {
        tornDown = true
        stopLoading()
        openUser = nil
        errorAlert?.dismiss(animated: false)
    }

    private func observePage() {
        guard !tornDown else { return }
        withObservationTracking {
            tableView.tintColor = .biliAccent
            updateIdentity(model.loadIdentity)
            let signedIn = model.isSignedIn
            let next = signedIn ? model.users : []
            let busy = model.isBusy
            let failure = model.loadFailure
            var nextFooter = MineFeedFooterState.none
            if next.isEmpty {
                let config = feedback(signedIn: signedIn, busy: busy, failure: failure)
                tableView.tableHeaderView = UIContentUnavailableView(configuration: config)
            } else {
                if tableView.tableHeaderView != nil { tableView.tableHeaderView = nil }
                if let failure {
                    nextFooter = .error(message: failure.message, retryTitle: String(localized: "Retry"))
                } else if busy {
                    nextFooter = .loading
                } else if model.hasMore {
                    nextFooter = .more(title: String(localized: "More"))
                }
            }
            apply(next, footer: nextFooter, busy: busy, failure: failure)
            if next.isEmpty { sizeFeedback() }
            presentErrorIfNeeded()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePage() }
        }
    }

    /// Appends and in-place edits update only the affected rows; any other change reloads.
    private func apply(
        _ next: [BlacklistResult.BlockedUser], footer nextFooter: MineFeedFooterState,
        busy: Bool, failure: BlockedUsersListModel.LoadFailure?
    ) {
        let old = rows
        let oldFooter = footer
        let busyChanged = busy != rowsBusy
        let footerChanged = oldFooter != nextFooter || footerFailure != failure
        // Read before the state changes, so the table holds the structure the batch update starts from.
        let synced = !old.isEmpty && !next.isEmpty
            && tableView.numberOfSections == (oldFooter == .none ? 1 : 2)
            && tableView.numberOfRows(inSection: 0) == old.count
        func commit() {
            rows = next
            footer = nextFooter
            rowsBusy = busy
            footerFailure = failure
        }
        guard synced, next.count >= old.count, next.map(\.mid).starts(with: old.map(\.mid)) else {
            commit()
            tableView.reloadData()
            return
        }
        let appended = (old.count..<next.count).map { IndexPath(row: $0, section: 0) }
        var refreshed = old.indices.filter { !Self.sameContent(old[$0], next[$0]) }.map { IndexPath(row: $0, section: 0) }
        UIView.performWithoutAnimation {
            if !appended.isEmpty || (oldFooter == .none) != (nextFooter == .none) {
                tableView.performBatchUpdates {
                    // UIKit can re-query the old counts at the start of a batch.
                    commit()
                    if !appended.isEmpty { tableView.insertRows(at: appended, with: .none) }
                    if oldFooter == .none, nextFooter != .none {
                        tableView.insertSections([1], with: .none)
                    } else if oldFooter != .none, nextFooter == .none {
                        tableView.deleteSections([1], with: .none)
                    }
                }
            } else {
                commit()
            }
            // Busy disables every unblock button; only rows on screen need the new state now.
            if busyChanged {
                let visible = (tableView.indexPathsForVisibleRows ?? []).filter { $0.section == 0 && $0.row < old.count }
                refreshed += visible.filter { !refreshed.contains($0) }
            }
            if footerChanged, oldFooter != .none, nextFooter != .none { refreshed.append(IndexPath(row: 0, section: 1)) }
            if !refreshed.isEmpty { tableView.reconfigureRows(at: refreshed) }
        }
    }

    private static func sameContent(_ lhs: BlacklistResult.BlockedUser, _ rhs: BlacklistResult.BlockedUser) -> Bool {
        lhs.mid == rhs.mid && lhs.uname == rhs.uname && lhs.face == rhs.face && lhs.sign == rhs.sign && lhs.mtime == rhs.mtime
    }

    private func updateIdentity(_ next: BlockedUsersListModel.LoadIdentity) {
        guard isActive, identity != next else { return }
        identity = next
        loadTask?.cancel()
        loadTask = nil
        refreshControl?.endRefreshing()
        guard model.isSignedIn else {
            cacheTask?.cancel()
            return
        }
        if !next.mutationPending { loadMore() }
    }

    private func loadMore(retrying failure: BlockedUsersListModel.LoadFailure? = nil) {
        guard isActive, model.isSignedIn, loadTask == nil else { return }
        // A membership change can invalidate an earlier failure before the next page is read.
        if let failure, model.loadFailure != failure { return }
        loadTask = Task { [weak self, model] in
            await model.loadMore(retrying: failure)
            if failure != nil { await model.loadBlocklistIfNeeded() }
            if !Task.isCancelled { self?.loadTask = nil }
        }
    }

    @objc private func refresh() {
        guard isActive, model.isSignedIn else {
            refreshControl?.endRefreshing()
            return
        }
        loadTask?.cancel()
        lastAutoLoadMID = nil
        loadTask = Task { [weak self, model] in
            await model.refresh()
            await model.loadBlocklistIfNeeded()
            guard !Task.isCancelled else { return }
            self?.loadTask = nil
            self?.refreshControl?.endRefreshing()
        }
    }

    private func feedback(
        signedIn: Bool, busy: Bool, failure: BlockedUsersListModel.LoadFailure?
    ) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        if !signedIn {
            config.image = UIImage(systemName: "person.crop.circle")
            config.text = String(localized: "Sign In Required")
        } else if busy || (!model.hasLoaded && failure == nil) {
            config = .loading()
        } else if let failure {
            config.image = UIImage(systemName: "exclamationmark.triangle")
            config.text = String(localized: "Load Failed")
            config.secondaryText = failure.message
            config.button = .filled()
            config.button.title = String(localized: "Retry")
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.loadMore(retrying: failure) }
        } else if model.hasMore {
            config.button = .bordered()
            config.button.title = String(localized: "More")
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.loadMore() }
        } else {
            config.image = UIImage(systemName: "hand.raised")
            config.text = String(localized: "No Blocked Users")
            config.secondaryText = String(localized: "Users you block on BiliBili appear here.")
        }
        config.background = .clear()
        config.textProperties.numberOfLines = 0
        config.secondaryTextProperties.numberOfLines = 0
        return config
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeFeedback()
    }

    // Keep the feedback inside the scroll view so empty pages still support pull-to-refresh.
    private func sizeFeedback() {
        guard let header = tableView.tableHeaderView else { return }
        let viewport = tableView.bounds.inset(by: tableView.adjustedContentInset)
        guard viewport.width > 0 else { return }
        let fit = header.systemLayoutSizeFitting(
            CGSize(width: viewport.width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        let height = max(viewport.height, ceil(fit.height))
        guard abs(header.frame.height - height) > 0.5 else { return }
        header.frame.size.height = height
        tableView.tableHeaderView = header
    }

    private func presentErrorIfNeeded() {
        guard let message = model.actionError, model.isSignedIn, !tornDown else {
            errorAlert?.dismiss(animated: false)
            return
        }
        guard isActive, view.window != nil, errorAlert == nil, presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Operation Failed"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.model.clearActionError()
        })
        errorAlert = alert
        present(alert, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { footer == .none ? 1 : 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? rows.count : 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 1 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "footer", for: indexPath)
            let failure = model.loadFailure
            (cell as? BlockedUsersFooterCell)?.feedback.configure(state: footer) { [weak self] in
                self?.loadMore(retrying: failure)
            }
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "user", for: indexPath)
        let user = rows[indexPath.row]
        (cell as? BlockedUsersCell)?.configure(user, busy: model.isBusy) { [weak self] in
            self?.unblock(user.mid)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.section == 0, indexPath.row == rows.count - 1, let mid = rows.last?.mid,
              isActive, model.hasMore, !model.isBusy, model.loadFailure == nil, loadTask == nil,
              lastAutoLoadMID != mid else { return }
        lastAutoLoadMID = mid
        loadMore()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard let mid = currentMID(at: indexPath) else { return }
        openUser?(mid)
    }

    private func currentMID(at indexPath: IndexPath) -> Int? {
        guard isActive, model.isSignedIn, indexPath.section == 0, rows.indices.contains(indexPath.row),
              model.users.indices.contains(indexPath.row), model.users[indexPath.row].mid == rows[indexPath.row].mid
        else { return nil }
        return rows[indexPath.row].mid
    }

    @discardableResult
    private func unblock(_ mid: Int) -> Bool {
        isActive && model.startUnblock(mid: mid)
    }

    override func tableView(
        _ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard !model.isBusy, let mid = currentMID(at: indexPath) else { return nil }
        let action = UIContextualAction(style: .normal, title: String(localized: "Unblock")) { [weak self] _, _, done in
            done(self?.unblock(mid) ?? false)
        }
        action.backgroundColor = .biliAccent
        return UISwipeActionsConfiguration(actions: [action])
    }
}

private final class BlockedUsersFooterCell: UITableViewCell {
    let feedback = MineFeedFooterView(frame: .zero)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        feedback.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(feedback)
        NSLayoutConstraint.activate([
            feedback.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            feedback.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            feedback.topAnchor.constraint(equalTo: contentView.topAnchor),
            feedback.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
