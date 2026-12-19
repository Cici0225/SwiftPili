import UIKit

struct OfflineDiscoveryItem: Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let durationSeconds: Int
    let fileSizeBytes: Int64
    let coverURL: String
    var quality: String = ""
    var progress: Double?
}

@MainActor
struct OfflineMetadata {
    let title: String
    let ownerName: String
    let qualityLabel: String
    let fileSizeBytes: Int64
    var isBangumi = false
    var isSplit = false
    var hasOfflineDanmaku = false
    var hasOfflineSubtitles = false
    var onOpenOriginal: (() -> Void)?
    var canExport = false
    var onExport: (() -> Void)?
    var sleepTimerOption: PlayerSleepTimerOption = .off
    var sleepTimerBadge: String?
    var onSelectSleepTimer: ((PlayerSleepTimerOption) -> Void)?
    var deleteAfterWatching = false
    var onToggleDeleteAfterWatching: (() -> Void)?
    var playlistQueue: PlaybackQueueContext?
    var isPlaying = false
    var orderOption: OfflinePlaylistOrderOption = .sequential
    var currentQueue: () -> PlaybackQueueContext? = { nil }
    var onSelectOrderOption: ((OfflinePlaylistOrderOption) -> Void)?
    var onSelectQueueItem: ((String) -> Void)?
    var onMoveQueueItems: ((IndexSet, Int) -> Void)?
    var onRemoveQueueItem: ((String) -> Void)?
    var otherDownloads: [OfflineDiscoveryItem] = []
    var onSelectOtherDownload: ((String) -> Void)?
    var onPlayAllDownloads: (() -> Void)?

    func hasSameHeader(as other: Self) -> Bool {
        title == other.title && ownerName == other.ownerName && qualityLabel == other.qualityLabel
            && fileSizeBytes == other.fileSizeBytes && isBangumi == other.isBangumi && isSplit == other.isSplit
            && hasOfflineDanmaku == other.hasOfflineDanmaku && hasOfflineSubtitles == other.hasOfflineSubtitles
            && (onOpenOriginal == nil) == (other.onOpenOriginal == nil)
            && canExport == other.canExport && (onExport == nil) == (other.onExport == nil)
            && sleepTimerOption == other.sleepTimerOption && sleepTimerBadge == other.sleepTimerBadge
            && (onSelectSleepTimer == nil) == (other.onSelectSleepTimer == nil)
            && deleteAfterWatching == other.deleteAfterWatching
            && (onToggleDeleteAfterWatching == nil) == (other.onToggleDeleteAfterWatching == nil)
            && orderOption == other.orderOption
            && playlistQueue?.kind == other.playlistQueue?.kind && playlistQueue?.currentIndex == other.playlistQueue?.currentIndex
            && playlistQueue?.totalCount == other.playlistQueue?.totalCount
            && otherDownloads.isEmpty == other.otherDownloads.isEmpty
            && (onPlayAllDownloads == nil) == (other.onPlayAllDownloads == nil)
    }
}

@MainActor
final class OfflineMetadataController: UITableViewController {
    private let header = UIStackView()
    private let heading = UILabel()
    private let metaLine = UILabel()
    private let owner = UILabel()
    private let actionButtons = UIStackView()
    let originalButton = DetailActionPillControl(frame: .zero)
    let exportButton = DetailActionPillControl(frame: .zero)
    let sleepTimerButton = DetailActionPillControl(frame: .zero)
    let deleteAfterButton = DetailActionPillControl(frame: .zero)
    private let divider = UIView()
    private let controls = UIStackView()
    private let queueTitle = UILabel()
    private let queueName = UILabel()
    private let trailingControls = UIStackView()
    let orderMenuButton = UIButton(type: .system)
    let edit = UIButton(type: .system)
    let playAllButton = UIButton(type: .system)
    private let hint = UILabel()
    private var data: OfflineMetadata?
    private var pendingScroll: String?
    private var headerNeedsMeasure = true
    private var queue: PlaybackQueueContext? { data?.playlistQueue }
    private var showsQueueRows: Bool { (queue?.totalCount ?? 0) > 1 }
    private var showsDiscoveryRows: Bool { !showsQueueRows && !(data?.otherDownloads.isEmpty ?? true) }
    private var editable: Bool { queue?.isMutableQueue == true && (queue?.totalCount ?? 0) > 1 }

    init() { super.init(style: .plain) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.estimatedRowHeight = 76
        tableView.rowHeight = UITableView.automaticDimension
        tableView.register(PlaylistDrawerCell.self, forCellReuseIdentifier: "offline")
        tableView.register(OfflineDiscoveryCell.self, forCellReuseIdentifier: OfflineDiscoveryCell.reuseID)
        tableView.showsVerticalScrollIndicator = true
        tableView.alwaysBounceVertical = true
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: AppSpacing.l, right: 0)
        if #available(iOS 26.0, *) {
            tableView.topEdgeEffect.isHidden = true
        }
        tableView.tintColor = .biliAccent

        header.axis = .vertical
        header.spacing = 10
        header.isLayoutMarginsRelativeArrangement = true
        header.insetsLayoutMarginsFromSafeArea = false

        heading.textColor = .label
        heading.numberOfLines = 0
        heading.lineBreakStrategy = .pushOut
        heading.adjustsFontForContentSizeCategory = true
        heading.accessibilityTraits.insert(.header)
        metaLine.textColor = .secondaryLabel
        metaLine.numberOfLines = 0
        metaLine.adjustsFontForContentSizeCategory = true

        owner.textColor = .label
        owner.numberOfLines = 0
        owner.adjustsFontForContentSizeCategory = true
        actionButtons.distribution = .fillEqually
        actionButtons.alignment = .center
        actionButtons.spacing = AppSpacing.xs

        originalButton.accessibilityIdentifier = "offlinePlayer.openOriginal"
        originalButton.addAction(UIAction { [weak self] _ in self?.data?.onOpenOriginal?() }, for: .touchUpInside)

        exportButton.accessibilityIdentifier = "offlinePlayer.export"
        exportButton.addAction(UIAction { [weak self] _ in self?.data?.onExport?() }, for: .touchUpInside)

        sleepTimerButton.accessibilityIdentifier = "offlinePlayer.sleepTimer"
        sleepTimerButton.showsMenuAsPrimaryAction = true

        deleteAfterButton.accessibilityIdentifier = "offlinePlayer.deleteAfterWatching"
        deleteAfterButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.data?.onToggleDeleteAfterWatching?()
        }, for: .touchUpInside)

        for button in [originalButton, exportButton, sleepTimerButton, deleteAfterButton] {
            actionButtons.addArrangedSubview(button)
        }

        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: AppStroke.hairlineWidth).isActive = true

        queueTitle.textColor = .label
        queueTitle.numberOfLines = 0
        queueTitle.adjustsFontForContentSizeCategory = true
        queueTitle.accessibilityTraits.insert(.header)
        queueName.textColor = .secondaryLabel
        queueName.font = .preferredFont(forTextStyle: .caption1)
        queueName.adjustsFontForContentSizeCategory = true
        let names = UIStackView(arrangedSubviews: [queueTitle, queueName])
        names.axis = .vertical
        names.spacing = 2

        orderMenuButton.accessibilityIdentifier = "offlinePlaylist.orderMenu"
        orderMenuButton.showsMenuAsPrimaryAction = true
        orderMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        edit.accessibilityIdentifier = "offlinePlaylist.toggleEdit"
        edit.setContentCompressionResistancePriority(.required, for: .horizontal)
        edit.addAction(UIAction { [weak self] _ in
            guard let self, editable, queue == data?.currentQueue() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            setEditing(!isEditing, animated: !UIAccessibility.isReduceMotionEnabled)
        }, for: .touchUpInside)

        playAllButton.accessibilityIdentifier = "offlinePlayer.playAllDiscovery"
        playAllButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        playAllButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.data?.onPlayAllDownloads?()
        }, for: .touchUpInside)

        trailingControls.spacing = AppSpacing.m
        trailingControls.alignment = .center
        trailingControls.setContentHuggingPriority(.required, for: .horizontal)
        for button in [orderMenuButton, edit, playAllButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        trailingControls.addArrangedSubview(orderMenuButton)
        trailingControls.addArrangedSubview(edit)
        trailingControls.addArrangedSubview(playAllButton)

        controls.alignment = .center
        controls.spacing = 8
        controls.addArrangedSubview(names)
        controls.addArrangedSubview(trailingControls)

        hint.text = String(localized: "Drag to reorder or remove items from this queue without deleting files.")
        hint.textColor = .secondaryLabel
        hint.font = .preferredFont(forTextStyle: .caption2)
        hint.adjustsFontForContentSizeCategory = true
        hint.numberOfLines = 0

        for view in [heading, owner, metaLine, actionButtons, divider, controls, hint] {
            header.addArrangedSubview(view)
        }
        header.setCustomSpacing(AppSpacing.s, after: heading)
        header.setCustomSpacing(AppSpacing.xs, after: owner)
        header.setCustomSpacing(12, after: metaLine)
        header.setCustomSpacing(12, after: actionButtons)
        header.setCustomSpacing(AppSpacing.s, after: divider)
        tableView.tableHeaderView = header

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (page: OfflineMetadataController, _) in page.renderHeader()
        }
    }

    func update(_ next: OfflineMetadata) {
        loadViewIfNeeded()
        let old = queue
        let oldDiscovery = data?.otherDownloads ?? []
        let playingChanged = data?.isPlaying != next.isPlaying
        let changedSplit = data?.isSplit != next.isSplit
        if changedSplit {
            // The split panel already accounts for the safe area.
            tableView.contentInsetAdjustmentBehavior = next.isSplit ? .never : .automatic
        }
        let changedHeader = data?.hasSameHeader(as: next) != true
        data = next
        if isEditing && (!editable || old?.kind != queue?.kind) {
            setEditing(false, animated: false)
        } else if changedHeader {
            renderHeader()
        }
        if old?.items != queue?.items || oldDiscovery != next.otherDownloads || changedSplit {
            tableView.reloadData()
        } else if old?.currentIndex != queue?.currentIndex || playingChanged {
            refreshVisibleRows()
        }
        if !isEditing, old?.currentItem?.id != queue?.currentItem?.id {
            pendingScroll = queue?.currentItem?.id
            view.setNeedsLayout()
        }
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing && editable, animated: animated)
        pendingScroll = nil
        renderHeader()
    }

    private func sectionAction(_ title: String, symbol: String, accent: Bool = false) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        let font = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: .semibold, traitCollection: traitCollection)
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
        config.imagePadding = AppSpacing.xs
        config.contentInsets = .init(top: 8, leading: 0, bottom: 8, trailing: 0)
        config.baseForegroundColor = accent ? .biliAccent : .secondaryLabel
        return config
    }

    private func renderHeader() {
        guard let data else { return }
        headerNeedsMeasure = true
        let showQueue = showsQueueRows
        let showDiscovery = showsDiscoveryRows
        let showSection = showQueue || showDiscovery
        let inset = data.isSplit ? 20 : AppSpacing.l
        header.directionalLayoutMargins = .init(top: inset, leading: inset, bottom: showSection ? AppSpacing.xs : inset, trailing: inset)
        heading.font = UIKitFeedFont.font(for: .editorialTitle, weight: .bold, traitCollection: traitCollection)
        heading.text = data.title

        owner.text = data.ownerName
        owner.isHidden = data.ownerName.isEmpty
        owner.font = UIKitFeedFont.font(for: .screenOwner, weight: .semibold, traitCollection: traitCollection)
        let size = data.fileSizeBytes > 0 ? DownloadsView.byteString(data.fileSizeBytes) : ""
        let parts = [String(localized: "Offline"), data.qualityLabel, size].filter { !$0.isEmpty }
        metaLine.font = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
        let line = NSMutableAttributedString(string: parts.joined(separator: "  "))
        var spoken = parts
        for (available, symbol, name) in [
            (data.hasOfflineDanmaku, "text.bubble", String(localized: "Local Danmaku")),
            (data.hasOfflineSubtitles, "captions.bubble", String(localized: "Local Subtitles"))
        ] where available {
            spoken.append(name)
            if let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: metaLine.font)) {
                line.append(NSAttributedString(string: "  "))
                line.append(NSAttributedString(attachment: NSTextAttachment(image: icon.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal))))
            }
        }
        metaLine.attributedText = line
        metaLine.accessibilityLabel = spoken.joined(separator: ", ")

        func action(_ button: DetailActionPillControl, _ icon: String, _ title: String, active: Bool = false) {
            button.configure(icon: icon, label: title, isActive: active, showsCaption: true,
                             compact: true, accessibilityLabel: title)
        }
        originalButton.isHidden = data.onOpenOriginal == nil
        if !originalButton.isHidden {
            let label = data.isBangumi ? String(localized: "Original Bangumi") : String(localized: "Original Video")
            action(originalButton, "arrow.up.forward.square", label)
        }

        exportButton.isHidden = data.onExport == nil
        exportButton.isEnabled = data.canExport
        if !exportButton.isHidden {
            action(exportButton, "square.and.arrow.up", String(localized: "Export"))
        }

        sleepTimerButton.isHidden = data.onSelectSleepTimer == nil
        if !sleepTimerButton.isHidden {
            let active = data.sleepTimerOption != .off
            let title = active ? (data.sleepTimerBadge ?? data.sleepTimerOption.label) : String(localized: "Sleep Timer")
            action(sleepTimerButton, active ? "moon.zzz.fill" : "moon.zzz", title, active: active)
            sleepTimerButton.accessibilityLabel = String(localized: "Sleep Timer")
            sleepTimerButton.accessibilityValue = active ? title : nil
            let options = PlayerMoreSheetPolicy.sleepTimerOptions(for: .offline)
            sleepTimerButton.menu = UIMenu(
                title: String(localized: "Sleep Timer"),
                options: .singleSelection,
                children: options.map { option in
                    UIAction(
                        title: option.label,
                        state: option == data.sleepTimerOption ? .on : .off
                    ) { [weak self] _ in
                        self?.data?.onSelectSleepTimer?(option)
                    }
                }
            )
        }

        deleteAfterButton.isHidden = data.onToggleDeleteAfterWatching == nil
        if !deleteAfterButton.isHidden {
            let armed = data.deleteAfterWatching
            action(deleteAfterButton, armed ? "trash.fill" : "trash",
                   armed ? String(localized: "Delete After: On") : String(localized: "Delete After"), active: armed)
            deleteAfterButton.accessibilityTraits = armed ? [.button, .selected] : .button
        }

        let hasAnyAction = ![originalButton, exportButton, sleepTimerButton, deleteAfterButton].allSatisfy(\.isHidden)
        actionButtons.isHidden = !hasAnyAction

        divider.isHidden = !showSection
        controls.isHidden = !showSection
        hint.isHidden = !isEditing

        if let queue, showQueue {
            queueTitle.font = UIKitFeedFont.font(for: .sectionTitle, traitCollection: traitCollection)
            queueTitle.text = String(format: String(localized: "Playback Queue %d / %d"), queue.displayIndex, queue.totalCount)
            let name = queue.offlineQueueName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            queueName.text = name
            queueName.isHidden = name.isEmpty || name == String(localized: "Offline Playlist")

            orderMenuButton.isHidden = false
            orderMenuButton.configuration = sectionAction(data.orderOption.label, symbol: data.orderOption.systemImage)
            orderMenuButton.menu = UIMenu(
                options: .singleSelection,
                children: OfflinePlaylistOrderOption.allCases.map { option in
                    UIAction(
                        title: option.label,
                        image: UIImage(systemName: option.systemImage),
                        state: option == data.orderOption ? .on : .off
                    ) { [weak self] _ in
                        guard let self, let queue = self.queue, queue == self.data?.currentQueue() else { return }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        self.data?.onSelectOrderOption?(option)
                    }
                }
            )

            edit.isHidden = !editable
            let action = queue.reorderAction(isEditing: isEditing)
            edit.configuration = sectionAction(action.title, symbol: action.symbol, accent: true)
            playAllButton.isHidden = true
        } else if showDiscovery {
            queueTitle.font = UIKitFeedFont.font(for: .sectionTitle, traitCollection: traitCollection)
            queueTitle.text = String(localized: "More Offline Videos")
            queueName.isHidden = true
            orderMenuButton.isHidden = true
            edit.isHidden = true
            playAllButton.isHidden = data.onPlayAllDownloads == nil
            if !playAllButton.isHidden {
                playAllButton.configuration = sectionAction(String(localized: "Play All"), symbol: "play.fill", accent: true)
            }
        } else {
            orderMenuButton.isHidden = true
            edit.isHidden = true
            playAllButton.isHidden = true
        }

        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.bounds.width
        guard width > 0, data != nil else { return }
        // The table lays out on every scroll frame; measure only after header content or width changes.
        if headerNeedsMeasure || header.frame.width != width {
            let available = width - header.layoutMargins.left - header.layoutMargins.right
            let actionsWidth = trailingControls.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
            let labelWidth = max(queueTitle.intrinsicContentSize.width,
                                 queueName.isHidden ? 0 : queueName.intrinsicContentSize.width)
            let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
                || labelWidth + controls.spacing + actionsWidth > available
            controls.axis = stacked ? .vertical : .horizontal
            controls.alignment = stacked ? .leading : .center
            headerNeedsMeasure = false
            let height = ceil(header.systemLayoutSizeFitting(
                CGSize(width: width, height: 0),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
            if abs(header.frame.height - height) > 0.5 || header.frame.width != width {
                header.frame.size = CGSize(width: width, height: height)
                tableView.tableHeaderView = header
            }
        }
        guard let id = pendingScroll, let queue, queue.currentItem?.id == id, queue.totalCount > 1 else { return }
        pendingScroll = nil
        tableView.scrollToRow(at: .init(row: queue.currentIndex, section: 0), at: .none, animated: false)
    }

    private func refreshVisibleRows() {
        guard let queue, showsQueueRows else { return }
        let inset: CGFloat = data?.isSplit == true ? 20 : AppSpacing.l
        for path in tableView.indexPathsForVisibleRows ?? [] where queue.items.indices.contains(path.row) {
            (tableView.cellForRow(at: path) as? PlaylistDrawerCell)?.configure(
                queue: queue, index: path.row, playing: data?.isPlaying == true,
                horizontalInset: inset, roundedHighlight: true
            )
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if let queue, showsQueueRows {
            return queue.items.count
        }
        if showsDiscoveryRows {
            return data?.otherDownloads.count ?? 0
        }
        return 0
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let inset: CGFloat = data?.isSplit == true ? 20 : AppSpacing.l
        if let queue, showsQueueRows {
            let dequeued = tableView.dequeueReusableCell(withIdentifier: "offline", for: path)
            guard let cell = dequeued as? PlaylistDrawerCell else { return dequeued }
            if queue.items.indices.contains(path.row) {
                cell.configure(queue: queue, index: path.row, playing: data?.isPlaying == true,
                               horizontalInset: inset, roundedHighlight: true)
            }
            return cell
        }
        let dequeued = tableView.dequeueReusableCell(withIdentifier: OfflineDiscoveryCell.reuseID, for: path)
        guard let cell = dequeued as? OfflineDiscoveryCell else { return dequeued }
        if let items = data?.otherDownloads, items.indices.contains(path.row) {
            cell.configure(items[path.row], inset: inset, width: tableView.bounds.width)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: false)
        guard !isEditing else { return }
        if let queue, showsQueueRows {
            guard queue == data?.currentQueue(), queue.items.indices.contains(path.row) else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            data?.onSelectQueueItem?(queue.items[path.row].id)
            return
        }
        if showsDiscoveryRows, let items = data?.otherDownloads, items.indices.contains(path.row) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            data?.onSelectOtherDownload?(items[path.row].id)
        }
    }

    override func tableView(_ tableView: UITableView, canEditRowAt path: IndexPath) -> Bool {
        showsQueueRows && editable && queue?.items.indices.contains(path.row) == true
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt path: IndexPath) -> Bool {
        self.tableView(tableView, canEditRowAt: path)
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        guard let queue, showsQueueRows, editable, queue == data?.currentQueue(),
              queue.items.indices.contains(source.row), queue.items.indices.contains(destination.row) else {
            Task { @MainActor [weak self] in self?.tableView.reloadData() }
            return
        }
        data?.onMoveQueueItems?(IndexSet(integer: source.row), destination.row + (source.row < destination.row ? 1 : 0))
        let updated = data?.currentQueue()
        if updated?.items.count == queue.items.count {
            data?.playlistQueue = updated
            renderHeader()
        }
        Task { @MainActor [weak self] in self?.tableView.reloadData() }
    }

    override func tableView(_ tableView: UITableView, commit style: UITableViewCell.EditingStyle, forRowAt path: IndexPath) {
        guard style == .delete, showsQueueRows, editable, let queue, queue == data?.currentQueue(),
              queue.items.indices.contains(path.row) else { return }
        data?.onRemoveQueueItem?(queue.items[path.row].id)
    }

    func tearDown() {
        data = nil
        pendingScroll = nil
        tableView.delegate = nil
        tableView.dataSource = nil
    }
}

private final class OfflineDiscoveryCell: UITableViewCell {
    static let reuseID = "offline.discovery"
    private let body = UIView()
    private lazy var row = UIKitVideoRowLayout(in: body)
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingConstraint: NSLayoutConstraint!
    private var item: OfflineDiscoveryItem?
    private var lastWidth: CGFloat = 0

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        contentView.insetsLayoutMarginsFromSafeArea = false
        contentView.preservesSuperviewLayoutMargins = false
        body.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(body)
        _ = row
        leadingConstraint = body.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: AppSpacing.l)
        trailingConstraint = body.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -AppSpacing.l)
        let bottomConstraint = body.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -AppSpacing.s)
        bottomConstraint.priority = .init(999)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: contentView.topAnchor, constant: AppSpacing.s),
            bottomConstraint,
            leadingConstraint,
            trailingConstraint
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (cell: OfflineDiscoveryCell, _) in cell.render(width: cell.body.bounds.width)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ item: OfflineDiscoveryItem, inset: CGFloat, width: CGFloat) {
        self.item = item
        if leadingConstraint.constant != inset {
            leadingConstraint.constant = inset
            trailingConstraint.constant = -inset
        }
        render(width: width - 2 * inset)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if abs(lastWidth - body.bounds.width) > 0.5 { render(width: body.bounds.width) }
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let apply = { self.body.alpha = highlighted ? 0.65 : 1 }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.14, animations: apply)
        } else {
            apply()
        }
    }

    private func render(width: CGFloat) {
        guard let item, width > 0 else { return }
        lastWidth = width
        let size = item.fileSizeBytes > 0 ? DownloadsView.byteString(item.fileSizeBytes) : ""
        let footer = [item.quality, size].filter { !$0.isEmpty }.joined(separator: "  ")
        row.configure(.init(style: .library, title: item.title, sources: VideoCoverSources(widescreen: item.coverURL),
                            duration: item.durationSeconds, subtitle: .text(item.subtitle), footer: .text(footer),
                            footerColor: .secondaryLabel, watchProgress: item.progress, columnWidth: width,
                            coverPresentation: CoverPresentation(aspect: .sixteenByNine, display: .fill)))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        item = nil
        row.reset()
    }
}
