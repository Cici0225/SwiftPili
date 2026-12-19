import UIKit

struct DownloadsIdentity: Hashable {
    let revision: UInt64
    let session: UUID

    @MainActor static var current: Self {
        Self(revision: AccountManager.shared.identityRevision, session: AuthManager.shared.sessionGeneration)
    }
}

@MainActor
enum DownloadsAlerts {
    static func unavailable(mutate: @escaping (Bool) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: String(localized: "Download unavailable"),
                                      message: String(localized: "Downloaded files are missing or corrupt."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Re-download"), style: .default) { _ in mutate(true) })
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { _ in mutate(false) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        return alert
    }

    static func failure(_ message: String, retry: (() -> Void)?) -> UIAlertController {
        let alert = UIAlertController(title: String(localized: "Download Failed"), message: message, preferredStyle: .alert)
        if let retry {
            alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { _ in retry() })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Copy"), style: .default) { _ in
            UIPasteboard.general.string = message
        })
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        return alert
    }

    static func confirmation(title: String, action: String, cancel: String = String(localized: "Cancel"),
                             confirm: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in confirm() })
        alert.addAction(UIAlertAction(title: cancel, style: .cancel))
        return alert
    }
}

extension DownloadsPageController {
    var acceptsActions: Bool { !retired && identity == .current }

    var canPresentDownloadAction: Bool {
        acceptsActions && viewIfLoaded?.window != nil && !isBeingDismissed && presentedViewController == nil
            && libraryNavigationOwner?.presentedViewController == nil
    }

    func show(_ alert: UIAlertController, source: CGRect? = nil) {
        guard canPresentDownloadAction else { return }
        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = source ?? CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1)
        }
        downloadAlert = alert
        present(alert, animated: true)
    }

    func confirm(_ request: DownloadsDeletion, source: CGRect? = nil) {
        guard !request.files.isEmpty else { return }
        show(DownloadsAlerts.confirmation(title: request.title, action: request.action) { [weak self] in
            guard let self, acceptsActions else { return }
            onDelete?(request)
        }, source: source)
    }

    func showFailure(_ message: String, task: DownloadManager.ActiveDownload) {
        let manager = DownloadManager.shared
        let retry = { [weak self] in
            guard self?.acceptsActions == true, manager.active.contains(task) else { return }
            manager.retry(id: task.id)
        }
        let canRetry = task.phase == .failed(message) && manager.active.contains(task)
        show(DownloadsAlerts.failure(message, retry: canRetry ? retry : nil))
    }

    func showUnavailable(_ file: DownloadFileSnapshot, source: CGRect? = nil) {
        let alert = DownloadsAlerts.unavailable { [weak self] redownload in
            guard let self, acceptsActions, !file.filesExist else { return }
            requestMutation(file, redownload: redownload, source: source)
        }
        show(alert)
    }

    // Both the missing-file alert and delete confirmation can lead to the export-lock sheet.
    func afterDownloadAlert(_ action: @escaping () -> Void) {
        guard let alert = downloadAlert, let presenter = alert.presentingViewController,
              presenter.presentedViewController === alert else { return action() }
        if let transition = alert.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { context in
               if !context.isCancelled { action() }
           }) { return }
        presenter.dismiss(animated: true, completion: action)
    }

    func presentStorageCleanup(
        provider: @escaping @MainActor () -> DownloadsStorageCleanupPlan,
        onDelete: @escaping @MainActor (DownloadsDeletion) -> Void
    ) {
        guard canPresentDownloadAction else { return }
        let controller = DownloadsStorageCleanupController(provider: provider, onDelete: onDelete)
        let nav = UINavigationController(rootViewController: controller)
        if DeviceCapability.supportsPadFormSheetPresentation {
            nav.modalPresentationStyle = .formSheet
        } else if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }
}

struct DownloadsStorageCleanupItem: Equatable {
    let file: DownloadFileSnapshot
    let title: String
    let ownerName: String
    let qualityLabel: String
    let bytes: Int64
    let isWatched: Bool
    let isMissing: Bool
}

struct DownloadsStorageCleanupPlan: Equatable {
    static let watchedThreshold: Double = 0.90

    let totalBytes: Int64
    let availableBytes: Int64?
    let totalCount: Int
    let watchedFiles: [DownloadFileSnapshot]
    let watchedBytes: Int64
    let missingFiles: [DownloadFileSnapshot]
    let largestItems: [DownloadsStorageCleanupItem]

    @MainActor
    init(library: [DownloadedVideo], brokenIDs: Set<String>, availableBytes: Int64?) {
        self.totalCount = library.count
        self.availableBytes = availableBytes
        self.totalBytes = library.reduce(Int64(0)) { $0 + max(0, $1.fileSizeBytes) }

        var watched: [DownloadFileSnapshot] = []
        var watchedTotal: Int64 = 0
        var missing: [DownloadFileSnapshot] = []
        var items: [DownloadsStorageCleanupItem] = []

        for video in library {
            let isMissing = brokenIDs.contains(video.id)
            let isWatched = !isMissing && (video.watchedFraction ?? 0) >= Self.watchedThreshold
            let snapshot = video.fileSnapshot
            if isMissing {
                missing.append(snapshot)
            }
            if isWatched {
                watched.append(snapshot)
                watchedTotal += max(0, video.fileSizeBytes)
            }
            items.append(DownloadsStorageCleanupItem(
                file: snapshot,
                title: video.title,
                ownerName: video.ownerName,
                qualityLabel: video.qualityLabel,
                bytes: max(0, video.fileSizeBytes),
                isWatched: isWatched,
                isMissing: isMissing
            ))
        }

        self.watchedFiles = watched
        self.watchedBytes = watchedTotal
        self.missingFiles = missing
        self.largestItems = items.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }
}

@MainActor
final class DownloadsStorageCleanupController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case summary
        case quickActions
        case largest
    }

    private enum QuickAction {
        case watched
        case missing
    }

    private let provider: @MainActor () -> DownloadsStorageCleanupPlan
    private let onDelete: @MainActor (DownloadsDeletion) -> Void
    private var plan: DownloadsStorageCleanupPlan
    private var quickActions: [QuickAction] = []

    init(
        provider: @escaping @MainActor () -> DownloadsStorageCleanupPlan,
        onDelete: @escaping @MainActor (DownloadsDeletion) -> Void
    ) {
        self.provider = provider
        self.onDelete = onDelete
        self.plan = provider()
        super.init(style: .insetGrouped)
        rebuildQuickActions()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Storage Cleanup")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(closeSheet)
        )
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "storage.cell")
    }

    @objc private func closeSheet() {
        dismiss(animated: true)
    }

    private func rebuildQuickActions() {
        var actions: [QuickAction] = []
        if !plan.watchedFiles.isEmpty { actions.append(.watched) }
        if !plan.missingFiles.isEmpty { actions.append(.missing) }
        quickActions = actions
    }

    private func reloadPlan() {
        plan = provider()
        rebuildQuickActions()
        tableView.reloadData()
        if plan.totalCount == 0 {
            dismiss(animated: true)
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .summary: 1
        case .quickActions: quickActions.count
        case .largest: plan.largestItems.count
        case .none: 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .summary: nil
        case .quickActions: quickActions.isEmpty ? nil : String(localized: "Quick Cleanup")
        case .largest: plan.largestItems.isEmpty ? nil : String(localized: "Largest Downloads")
        case .none: nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "storage.cell", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default
        var config = UIListContentConfiguration.subtitleCell()

        switch Section(rawValue: indexPath.section) {
        case .summary:
            cell.selectionStyle = .none
            config.image = UIImage(systemName: "internaldrive.fill")
            config.imageProperties.tintColor = .biliAccent
            let countText = String(format: String(localized: "%lld videos"), plan.totalCount)
            config.text = "\(DownloadsView.byteString(plan.totalBytes))  \(countText)"
            config.textProperties.font = .preferredFont(forTextStyle: .headline)
            if let available = plan.availableBytes {
                config.secondaryText = String(format: String(localized: "%@ available"), DownloadsView.byteString(available))
            }
            config.secondaryTextProperties.color = .secondaryLabel
        case .quickActions:
            switch quickActions[indexPath.row] {
            case .watched:
                config.image = UIImage(systemName: "checkmark.circle.fill")
                config.imageProperties.tintColor = .systemGreen
                config.text = String(format: String(localized: "Clean Watched (%lld)"), plan.watchedFiles.count)
                config.secondaryText = String(format: String(localized: "Free %@"), DownloadsView.byteString(plan.watchedBytes))
                config.secondaryTextProperties.color = .secondaryLabel
                cell.accessoryType = .disclosureIndicator
            case .missing:
                config.image = UIImage(systemName: "exclamationmark.triangle.fill")
                config.imageProperties.tintColor = .systemRed
                config.text = String(format: String(localized: "Clean Missing (%lld)"), plan.missingFiles.count)
                config.secondaryText = String(localized: "Remove records whose local files are missing")
                config.secondaryTextProperties.color = .secondaryLabel
                cell.accessoryType = .disclosureIndicator
            }
        case .largest:
            let item = plan.largestItems[indexPath.row]
            cell.selectionStyle = .none
            config.text = item.title
            config.textProperties.numberOfLines = 1
            var meta: [String] = [DownloadsView.byteString(item.bytes)]
            if !item.qualityLabel.isEmpty { meta.append(item.qualityLabel) }
            if item.isWatched {
                meta.append(String(localized: "Watched"))
            } else if item.isMissing {
                meta.append(String(localized: "Missing files"))
            } else if !item.ownerName.isEmpty {
                meta.append(item.ownerName)
            }
            config.secondaryText = meta.joined(separator: "  ")
            config.secondaryTextProperties.color = item.isMissing ? .systemRed : .secondaryLabel
            var buttonConfig = UIButton.Configuration.tinted()
            buttonConfig.baseForegroundColor = .systemRed
            buttonConfig.baseBackgroundColor = .systemRed
            buttonConfig.buttonSize = .small
            buttonConfig.cornerStyle = .capsule
            buttonConfig.image = UIImage(systemName: "trash")
            let deleteButton = UIButton(configuration: buttonConfig)
            deleteButton.accessibilityLabel = String(localized: "Delete")
            deleteButton.sizeToFit()
            deleteButton.addAction(UIAction { [weak self] _ in
                self?.confirmDelete(
                    DownloadsDeletion(
                        scope: .selected,
                        files: [item.file],
                        title: item.title,
                        action: String(localized: "Delete")
                    )
                )
            }, for: .touchUpInside)
            cell.accessoryView = deleteButton
        case .none:
            break
        }

        cell.contentConfiguration = config
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .quickActions else { return }
        switch quickActions[indexPath.row] {
        case .watched:
            let title = String(
                format: String(localized: "Delete %lld watched videos (%@)?"),
                plan.watchedFiles.count,
                DownloadsView.byteString(plan.watchedBytes)
            )
            confirmDelete(DownloadsDeletion(
                scope: .watched,
                files: plan.watchedFiles,
                title: title,
                action: String(localized: "Clean Watched")
            ))
        case .missing:
            let title = String(
                format: String(localized: "Remove %d downloads with missing files?"),
                plan.missingFiles.count
            )
            confirmDelete(DownloadsDeletion(
                scope: .missing,
                files: plan.missingFiles,
                title: title,
                action: String(localized: "Clean Missing")
            ))
        }
    }

    private func confirmDelete(_ request: DownloadsDeletion) {
        guard !request.files.isEmpty else { return }
        let alert = DownloadsAlerts.confirmation(title: request.title, action: request.action) { [weak self] in
            guard let self else { return }
            onDelete(request)
            reloadPlan()
        }
        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }
}
