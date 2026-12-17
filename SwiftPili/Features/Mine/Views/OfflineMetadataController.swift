import UIKit

@MainActor
struct OfflineMetadata {
    let title: String
    let ownerName: String
    let qualityLabel: String
    let fileSizeBytes: Int64
    var isBangumi = false
    var isSplit = false
    var onOpenOriginal: (() -> Void)?
    var playlistQueue: PlaybackQueueContext?
    var isPlaying = false
    var orderOption: OfflinePlaylistOrderOption = .sequential
    var currentQueue: () -> PlaybackQueueContext? = { nil }
    var onSelectOrderOption: ((OfflinePlaylistOrderOption) -> Void)?
    var onSelectQueueItem: ((String) -> Void)?
    var onMoveQueueItems: ((IndexSet, Int) -> Void)?
    var onRemoveQueueItem: ((String) -> Void)?

    func hasSameHeader(as other: Self) -> Bool {
        title == other.title && ownerName == other.ownerName && qualityLabel == other.qualityLabel
            && fileSizeBytes == other.fileSizeBytes && isBangumi == other.isBangumi && isSplit == other.isSplit
            && (onOpenOriginal == nil) == (other.onOpenOriginal == nil) && orderOption == other.orderOption
            && playlistQueue?.kind == other.playlistQueue?.kind && playlistQueue?.currentIndex == other.playlistQueue?.currentIndex
            && playlistQueue?.totalCount == other.playlistQueue?.totalCount
    }
}

@MainActor
final class OfflineMetadataController: UITableViewController {
    private let header = UIStackView()
    private let heading = UILabel()
    private let owner = UILabel()
    private let badges = UIStackView()
    private let original = UIButton(type: .system)
    private let controls = UIStackView()
    private let queueTitle = UILabel()
    private let queueName = UILabel()
    private let edit = UIButton(type: .system)
    private let orderScroll = UIScrollView()
    private let orderButtons = UIStackView()
    private let hint = UILabel()
    private var data: OfflineMetadata?
    private var compactBadges = false
    private var pendingScroll: String?
    private var queue: PlaybackQueueContext? { data?.playlistQueue }
    private var editable: Bool { queue?.isMutableQueue == true && (queue?.totalCount ?? 0) > 1 }

    init() { super.init(style: .plain) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.estimatedRowHeight = 76
        tableView.rowHeight = UITableView.automaticDimension
        tableView.register(PlaylistDrawerCell.self, forCellReuseIdentifier: "offline")
        tableView.showsVerticalScrollIndicator = false
        tableView.alwaysBounceVertical = false
        tableView.tintColor = .biliAccent
        header.axis = .vertical
        header.spacing = 12
        header.isLayoutMarginsRelativeArrangement = true
        heading.numberOfLines = 0
        heading.accessibilityTraits.insert(.header)
        owner.textColor = .secondaryLabel
        badges.spacing = 6
        badges.alignment = .leading
        original.contentHorizontalAlignment = .leading
        original.accessibilityIdentifier = "offlinePlayer.openOriginal"
        original.addAction(UIAction { [weak self] _ in self?.data?.onOpenOriginal?() }, for: .touchUpInside)
        queueTitle.numberOfLines = 0
        queueTitle.accessibilityTraits.insert(.header)
        queueName.textColor = .secondaryLabel
        queueName.font = .preferredFont(forTextStyle: .caption1)
        queueName.adjustsFontForContentSizeCategory = true
        let names = UIStackView(arrangedSubviews: [queueTitle, queueName])
        names.axis = .vertical
        names.spacing = 2
        controls.alignment = .center
        controls.spacing = 8
        controls.addArrangedSubview(names)
        controls.addArrangedSubview(edit)
        edit.accessibilityIdentifier = "offlinePlaylist.toggleEdit"
        edit.setContentCompressionResistancePriority(.required, for: .horizontal)
        edit.addAction(UIAction { [weak self] _ in
            guard let self, editable, queue == data?.currentQueue() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            setEditing(!isEditing, animated: !UIAccessibility.isReduceMotionEnabled)
        }, for: .touchUpInside)
        orderScroll.scrollsToTop = false
        orderScroll.showsHorizontalScrollIndicator = false
        orderButtons.spacing = 6
        orderButtons.translatesAutoresizingMaskIntoConstraints = false
        orderScroll.addSubview(orderButtons)
        let guide = orderScroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            orderButtons.topAnchor.constraint(equalTo: guide.topAnchor), orderButtons.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            orderButtons.leadingAnchor.constraint(equalTo: guide.leadingAnchor), orderButtons.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            orderButtons.heightAnchor.constraint(equalTo: orderScroll.frameLayoutGuide.heightAnchor),
        ])
        let minimum = orderScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimum.priority = UILayoutPriority(999)
        minimum.isActive = true
        for option in OfflinePlaylistOrderOption.allCases {
            let button = UIButton(type: .system)
            button.accessibilityIdentifier = "offlinePlaylist.order.\(option.rawValue)"
            button.addAction(UIAction { [weak self] _ in
                guard let self, let queue, queue == data?.currentQueue() else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                data?.onSelectOrderOption?(option)
            }, for: .touchUpInside)
            orderButtons.addArrangedSubview(button)
        }
        hint.text = String(localized: "Drag to reorder or remove items from this queue without deleting files.")
        hint.textColor = .secondaryLabel
        hint.font = .preferredFont(forTextStyle: .caption2)
        hint.adjustsFontForContentSizeCategory = true
        hint.numberOfLines = 0
        for view in [heading, owner, badges, original, controls, orderScroll, hint] { header.addArrangedSubview(view) }
        tableView.tableHeaderView = header
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (page: OfflineMetadataController, _) in page.renderHeader()
        }
    }

    func update(_ next: OfflineMetadata) {
        loadViewIfNeeded()
        let old = queue
        let playingChanged = data?.isPlaying != next.isPlaying
        let changedHeader = data?.hasSameHeader(as: next) != true
        data = next
        if isEditing && (!editable || old?.kind != queue?.kind) { setEditing(false, animated: false) }
        else if changedHeader { renderHeader() }
        if old?.items != queue?.items {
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

    private func renderHeader() {
        guard let data else { return }
        let inset = data.isSplit ? 20 : AppSpacing.l
        header.directionalLayoutMargins = .init(top: inset, leading: inset, bottom: inset, trailing: inset)
        heading.font = UIKitFeedFont.font(for: .screenTitle, weight: .bold, traitCollection: traitCollection)
        heading.text = data.title
        owner.font = UIKitFeedFont.font(for: .screenOwner, traitCollection: traitCollection)
        owner.text = data.ownerName
        owner.isHidden = data.ownerName.isEmpty
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        controls.axis = large ? .vertical : .horizontal
        controls.alignment = large ? .leading : .center
        compactBadges = tableView.bounds.width > 0 && tableView.bounds.width < 345
        badges.axis = large || compactBadges ? .vertical : .horizontal
        for child in badges.arrangedSubviews { child.removeFromSuperview() }
        let size = data.fileSizeBytes > 0 ? ByteCountFormatter.string(fromByteCount: data.fileSizeBytes, countStyle: .file) : ""
        for (text, icon) in [(String(localized: "Offline"), "arrow.down.circle.fill"), (data.qualityLabel, ""), (size, "internaldrive")] where !text.isEmpty {
            var config = UIButton.Configuration.tinted()
            config.title = text
            config.image = icon.isEmpty ? nil : UIImage(systemName: icon)
            config.imagePadding = 4
            config.buttonSize = .small
            config.cornerStyle = .capsule
            config.baseForegroundColor = badges.arrangedSubviews.isEmpty ? .biliAccent : .secondaryLabel
            let badge = UIButton(configuration: config)
            badge.isUserInteractionEnabled = false
            badge.accessibilityTraits = .staticText
            badges.addArrangedSubview(badge)
        }
        if badges.axis == .horizontal { badges.addArrangedSubview(UIView()) }
        original.isHidden = data.onOpenOriginal == nil
        var link = UIButton.Configuration.bordered()
        link.title = data.isBangumi ? String(localized: "View Original Bangumi") : String(localized: "View Original Video")
        link.image = UIImage(systemName: "arrow.up.forward.app")
        link.imagePadding = 6
        link.buttonSize = .small
        original.configuration = link
        let showQueue = queue?.isEmpty == false
        controls.isHidden = !showQueue
        orderScroll.isHidden = !showQueue
        hint.isHidden = !isEditing
        edit.isHidden = !editable
        if let queue, showQueue {
            queueTitle.font = .preferredFont(forTextStyle: .headline)
            queueTitle.text = String(format: String(localized: "Offline Playlist (%d / %d)"), queue.displayIndex, queue.totalCount)
            let name = queue.offlineQueueName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            queueName.text = name
            queueName.isHidden = name.isEmpty || name == String(localized: "Offline Playlist")
            var editConfig = UIButton.Configuration.tinted()
            editConfig.title = isEditing ? String(localized: "Done Reordering") : String(localized: "Reorder")
            editConfig.image = UIImage(systemName: isEditing ? "checkmark" : "arrow.up.arrow.down")
            editConfig.imagePadding = 4
            editConfig.buttonSize = .small
            edit.configuration = editConfig
            for (option, button) in zip(OfflinePlaylistOrderOption.allCases, orderButtons.arrangedSubviews.compactMap({ $0 as? UIButton })) {
                let selected = option == data.orderOption
                var config = selected ? UIButton.Configuration.filled() : .tinted()
                config.title = option.label
                config.image = UIImage(systemName: option.systemImage)
                config.imagePadding = 4
                config.buttonSize = .small
                config.cornerStyle = .capsule
                button.configuration = config
                button.accessibilityTraits = selected ? [.button, .selected] : .button
            }
        }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = tableView.bounds.width
        guard width > 0, data != nil else { return }
        if compactBadges != (width < 345) { renderHeader() }
        let height = ceil(header.systemLayoutSizeFitting(CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
        if abs(header.frame.height - height) > 0.5 || header.frame.width != width {
            header.frame.size = CGSize(width: width, height: height)
            tableView.tableHeaderView = header
        }
        guard let id = pendingScroll, let queue, queue.currentItem?.id == id, queue.totalCount > 1 else { return }
        pendingScroll = nil
        tableView.scrollToRow(at: .init(row: queue.currentIndex, section: 0), at: .none, animated: false)
    }

    private func refreshVisibleRows() {
        guard let queue else { return }
        for path in tableView.indexPathsForVisibleRows ?? [] where queue.items.indices.contains(path.row) {
            (tableView.cellForRow(at: path) as? PlaylistDrawerCell)?.configure(queue: queue, index: path.row, playing: data?.isPlaying == true)
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard let queue, queue.totalCount > 1 else { return 0 }
        return queue.items.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "offline", for: path) as! PlaylistDrawerCell
        if let queue, queue.items.indices.contains(path.row) {
            cell.configure(queue: queue, index: path.row, playing: data?.isPlaying == true)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: false)
        guard !isEditing, let queue, queue == data?.currentQueue(), queue.items.indices.contains(path.row) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        data?.onSelectQueueItem?(queue.items[path.row].id)
    }

    override func tableView(_ tableView: UITableView, canEditRowAt path: IndexPath) -> Bool {
        editable && queue?.items.indices.contains(path.row) == true
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt path: IndexPath) -> Bool {
        self.tableView(tableView, canEditRowAt: path)
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        guard let queue, editable, queue == data?.currentQueue(), queue.items.indices.contains(source.row),
              queue.items.indices.contains(destination.row) else {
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
        guard style == .delete, editable, let queue, queue == data?.currentQueue(), queue.items.indices.contains(path.row) else { return }
        data?.onRemoveQueueItem?(queue.items[path.row].id)
    }

    func tearDown() {
        data = nil
        pendingScroll = nil
        tableView.delegate = nil
        tableView.dataSource = nil
    }
}
