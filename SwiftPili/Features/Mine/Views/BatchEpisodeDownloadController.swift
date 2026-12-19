import UIKit

final class BatchEpisodeDownloadController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let titleLabel = UILabel()
    private let summary = UILabel()
    private let quality = UIButton(type: .system)
    private let selectAll = UIButton(type: .system)
    private let deselectAll = UIButton(type: .system)
    private let confirm = UIButton(type: .system)
    private let table = UITableView(frame: .zero, style: .plain)
    private let stack = UIStackView()
    private let actions = UIStackView()
    private lazy var header = makeHeader()

    private var selection = BatchDownloadSelectionState(items: [])
    private var qualities: [DownloadQualityOption] = []
    private var qualityCode: Int?
    private var onConfirm: (([BatchDownloadEpisodeItem], Int) -> Void)?
    private var onCancel: (() -> Void)?
    private var finished = false
    private let session = AuthManager.shared.sessionGeneration
    private let identityRevision = AccountManager.shared.identityRevision
    private var snapshots: [DownloadFileSnapshot] = []
    private var verified: Set<DownloadFileSnapshot> = []
    private var active: [(String, Double?)] = []
    private(set) var validation: Task<Void, Never>?
    private var menuRevision = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "Batch Download")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(
            title: String(localized: "Cancel")
        ) { [weak self] _ in self?.cancel() })
        quality.accessibilityIdentifier = "batchDownload.qualityMenu"
        quality.showsMenuAsPrimaryAction = true
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: quality)

        table.dataSource = self
        table.delegate = self
        table.register(BatchEpisodeCell.self, forCellReuseIdentifier: "episode")
        table.rowHeight = UITableView.automaticDimension
        table.estimatedRowHeight = 60
        table.contentInsetAdjustmentBehavior = .never

        let footer = makeFooter()
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(table)
        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(footer)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            confirm.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
        updateFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: BatchEpisodeDownloadController, _) in
            page.updateFonts()
            page.table.reloadData()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard table.tableHeaderView === header, table.bounds.width > 0 else { return }
        let size = header.systemLayoutSizeFitting(
            CGSize(width: table.bounds.width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        if header.frame.size != size {
            header.frame.size = size
            table.tableHeaderView = header
        }
    }

    private func updateFonts() {
        func size(_ style: UIFont.TextStyle) -> CGFloat {
            UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection).pointSize
        }
        titleLabel.font = .systemFont(ofSize: size(.subheadline), weight: .semibold)
        summary.font = .monospacedDigitSystemFont(ofSize: size(.caption1), weight: .regular)
        for button in [selectAll, deselectAll] {
            button.titleLabel?.font = .systemFont(ofSize: size(.footnote), weight: .medium)
        }
        confirm.setNeedsUpdateConfiguration()
        quality.setNeedsUpdateConfiguration()
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        actions.axis = large ? .vertical : .horizontal
        actions.alignment = large ? .leading : .center
        actions.arrangedSubviews.last?.isHidden = large
        if large, table.tableHeaderView == nil {
            header.removeFromSuperview()
            header.translatesAutoresizingMaskIntoConstraints = true
            table.tableHeaderView = header
        } else if !large, table.tableHeaderView != nil {
            table.tableHeaderView = nil
            stack.insertArrangedSubview(header, at: 0)
        }
        view.setNeedsLayout()
    }

    func update(
        title: String, items: [BatchDownloadEpisodeItem], qualities: [DownloadQualityOption],
        initialSelectedID: String?, snapshots: [DownloadFileSnapshot], active: [(String, Double?)],
        identityRevision: UInt64,
        onConfirm: @escaping ([BatchDownloadEpisodeItem], Int) -> Void, onCancel: @escaping () -> Void
    ) {
        guard !finished else { return }
        guard identityRevision == self.identityRevision, session == AuthManager.shared.sessionGeneration else {
            self.onCancel = onCancel
            Task { @MainActor [weak self] in self?.cancel() }
            return
        }
        self.active = active
        if self.snapshots != snapshots {
            self.snapshots = snapshots
            validation?.cancel()
            validation = nil
            verified.formIntersection(snapshots)
            if !snapshots.isEmpty {
                validation = Task { [weak self] in
                    guard let valid = try? await DownloadFileSnapshot.validSnapshots(in: snapshots),
                          !Task.isCancelled, let self, !self.finished else { return }
                    self.validation = nil
                    self.verified = valid
                    let statuses = self.liveStatuses
                    self.changeSelection { $0.reconcileStatuses(statuses) }
                }
            }
        }
        update(title: title, items: items, qualities: qualities, initialSelectedID: initialSelectedID,
               statuses: liveStatuses, onConfirm: onConfirm, onCancel: onCancel)
        confirm.isEnabled = validation == nil && !selection.selectedIDs.isEmpty
    }

    private var liveStatuses: [String: BatchDownloadItemStatus] {
        BatchDownloadSelectionState.liveStatuses(snapshots: snapshots, validDownloads: verified, active: active)
    }

    func update(
        title: String, items: [BatchDownloadEpisodeItem], qualities: [DownloadQualityOption],
        initialSelectedID: String?, statuses: [String: BatchDownloadItemStatus],
        onConfirm: @escaping ([BatchDownloadEpisodeItem], Int) -> Void, onCancel: @escaping () -> Void
    ) {
        guard !finished else { return }
        loadViewIfNeeded()
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        titleLabel.text = title
        let options = qualities.isEmpty ? BatchDownloadSelectionState.fallbackQualities() : qualities
        let accent = UIColor.biliAccent
        let accentChanged = quality.tintColor != accent
        let changedItems = selection.items != items
        let changedIDs = changedItems && !selection.items.elementsEqual(items, by: { $0.id == $1.id })
        if self.qualities != options || accentChanged || changedIDs {
            self.qualities = options
            if changedIDs || !options.contains(where: { $0.code == qualityCode }) {
                qualityCode = BatchDownloadSelectionState.defaultQualityCode(from: options)
            }
            quality.tintColor = accent
            confirm.tintColor = accent
            updateMenu()
        }

        if changedItems || (items.isEmpty && table.backgroundView == nil) {
            let initial = initialSelectedID.map { Set([$0]) } ?? []
            selection = BatchDownloadSelectionState(
                items: items, statuses: statuses, initialSelection: changedIDs ? initial : selection.selectedIDs
            )
            if items.isEmpty {
                var empty = UIContentUnavailableConfiguration.empty()
                empty.text = String(localized: "No Downloadable Episodes")
                empty.image = UIImage(systemName: "arrow.down.circle")
                table.backgroundView = UIContentUnavailableView(configuration: empty)
            } else {
                table.backgroundView = nil
            }
            table.reloadData()
            refreshControls()
        } else if accentChanged || selection.statuses != statuses {
            changeSelection(refreshAll: accentChanged) { $0.reconcileStatuses(statuses) }
        }
    }

    private func makeHeader() -> UIStackView {
        titleLabel.numberOfLines = 2
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 0
        selectAll.accessibilityIdentifier = "batchDownload.selectAllUncached"
        selectAll.setTitle(String(localized: "Select All Uncached"), for: .normal)
        selectAll.addAction(UIAction { [weak self] _ in
            self?.changeSelection { $0.selectAllUncached() }
        }, for: .primaryActionTriggered)
        deselectAll.accessibilityIdentifier = "batchDownload.deselectAll"
        deselectAll.setTitle(String(localized: "Deselect All"), for: .normal)
        deselectAll.addAction(UIAction { [weak self] _ in
            self?.changeSelection { $0.deselectAll() }
        }, for: .primaryActionTriggered)
        for button in [selectAll, deselectAll] {
            button.titleLabel?.numberOfLines = 0
            button.titleLabel?.lineBreakMode = .byWordWrapping
            actions.addArrangedSubview(button)
        }
        actions.addArrangedSubview(UIView())
        actions.spacing = 12
        let header = UIStackView(arrangedSubviews: [titleLabel, summary, actions])
        header.axis = .vertical
        header.spacing = 2
        header.setCustomSpacing(8, after: summary)
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = .init(top: 10, leading: 16, bottom: 10, trailing: 16)
        let line = divider()
        header.addSubview(line)
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        ])
        return header
    }

    private func makeFooter() -> UIView {
        let footer = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        var config = UIButton.Configuration.filled()
        config.titleLineBreakMode = .byWordWrapping
        config.titleAlignment = .center
        config.contentInsets = .init(top: 12, leading: 12, bottom: 12, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .preferredFont(forTextStyle: .headline)
            return result
        }
        confirm.configuration = config
        confirm.accessibilityIdentifier = "batchDownload.confirm"
        confirm.addAction(UIAction { [weak self] _ in self?.submit() }, for: .primaryActionTriggered)
        confirm.translatesAutoresizingMaskIntoConstraints = false
        footer.contentView.addSubview(confirm)
        NSLayoutConstraint.activate([
            confirm.topAnchor.constraint(equalTo: footer.contentView.topAnchor, constant: 12),
            confirm.leadingAnchor.constraint(equalTo: footer.contentView.leadingAnchor, constant: 16),
            confirm.trailingAnchor.constraint(equalTo: footer.contentView.trailingAnchor, constant: -16)
        ])
        return footer
    }

    private func divider() -> UIView {
        let line = UIView()
        line.backgroundColor = AppDivider.subtle.color
        AppDivider.constraint(for: line).isActive = true
        return line
    }

    private func updateMenu() {
        menuRevision += 1
        let revision = menuRevision
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(
            textStyle: .caption2, scale: .small
        ))
        config.imagePlacement = .trailing
        config.imagePadding = 4
        config.title = qualities.first { $0.code == qualityCode }?.label
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .medium)
            return result
        }
        quality.configuration = config
        quality.menu = UIMenu(children: qualities.map { option in
            UIAction(title: option.label, state: option.code == qualityCode ? .on : .off) { [weak self] _ in
                guard let self, !self.finished, self.menuRevision == revision else { return }
                self.qualityCode = option.code
                self.updateMenu()
            }
        })
    }

    private func changeSelection(refreshAll: Bool = false, _ change: (inout BatchDownloadSelectionState) -> Void) {
        guard !finished else { return }
        let previous = selection
        change(&selection)
        refreshControls()
        // Avoid scheduling table updates that can outlive the window. Other rows refresh in willDisplay.
        guard let window = table.window, !window.isHidden, !table.bounds.isEmpty else { return }
        for case let cell as BatchEpisodeCell in table.visibleCells {
            guard let path = table.indexPath(for: cell), selection.items.indices.contains(path.row) else { continue }
            let id = selection.items[path.row].id
            if refreshAll || previous.status(for: id) != selection.status(for: id)
                || previous.selectedIDs.contains(id) != selection.selectedIDs.contains(id) {
                configure(cell, at: path)
            }
        }
    }

    private func refreshControls() {
        let count = selection.selectedCount
        let total = selection.items.count
        let cached = selection.cachedCount
        let active = selection.downloadingCount
        summary.text = active > 0
            ? String(format: String(localized: "%lld cached, %lld downloading, %lld total"), cached, active, total)
            : String(format: String(localized: "%lld of %lld cached"), cached, total)
        selectAll.isEnabled = selection.hasSelectableUncachedItems && !selection.allUncachedSelected
        deselectAll.isEnabled = count > 0
        confirm.isEnabled = count > 0 && validation == nil && !finished
        confirm.configuration?.title = String(format: String(localized: "Cache Selected (%lld)"), count)
        if table.tableHeaderView != nil { view.setNeedsLayout() }
    }

    private func submit() {
        let items = selection.selectedItems
        guard !finished, validation == nil, !items.isEmpty, let qualityCode else { return }
        guard session == AuthManager.shared.sessionGeneration else { cancel(); return }
        let callback = onConfirm
        tearDown()
        callback?(items, qualityCode)
    }

    private func cancel() {
        guard !finished else { return }
        let callback = onCancel
        tearDown()
        callback?()
    }

    func tearDown() {
        finished = true
        validation?.cancel()
        validation = nil
        onConfirm = nil
        onCancel = nil
        confirm.isEnabled = false
        quality.menu = nil
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        selection.items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let dequeued = tableView.dequeueReusableCell(withIdentifier: "episode", for: indexPath)
        guard let cell = dequeued as? BatchEpisodeCell else { return dequeued }
        configure(cell, at: indexPath)
        return cell
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if let cell = cell as? BatchEpisodeCell { configure(cell, at: indexPath) }
    }

    private func configure(_ cell: BatchEpisodeCell, at path: IndexPath) {
        guard selection.items.indices.contains(path.row) else { return }
        let item = selection.items[path.row]
        cell.configure(item: item, status: selection.status(for: item.id), selected: selection.selectedIDs.contains(item.id))
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard selection.items.indices.contains(indexPath.row),
              selection.status(for: selection.items[indexPath.row].id).isSelectable else { return nil }
        return indexPath
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if tableView.window != nil, tableView.indexPathForSelectedRow == indexPath {
            tableView.deselectRow(at: indexPath, animated: false)
        }
        guard selection.items.indices.contains(indexPath.row) else { return }
        let id = selection.items[indexPath.row].id
        changeSelection { $0.toggle(id) }
    }
}
