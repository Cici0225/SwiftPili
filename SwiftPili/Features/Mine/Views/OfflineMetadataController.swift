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
    var ownerAvatarURL: String? = nil
    var ownerMid: Int? = nil
    var codecs: String = ""
    var videoWidth: Int? = nil
    var videoHeight: Int? = nil
    var addedAt: Date? = nil
    var bvid: String = ""
    var partTitle: String? = nil
    var seasonTitle: String? = nil
    var hasOfflineDanmaku = false
    var hasOfflineSubtitles = false
    var onOpenOwner: (() -> Void)? = nil
    var onOpenOriginal: (() -> Void)?
    var canExport = false
    var onExport: (() -> Void)?
    var sleepTimerOption: PlayerSleepTimerOption = .off
    var sleepTimerBadge: String?
    var onSelectSleepTimer: ((PlayerSleepTimerOption) -> Void)?
    var deleteAfterWatching = false
    var onToggleDeleteAfterWatching: (() -> Void)?
    var canDeleteLocal = false
    var onDeleteLocal: (() -> Void)? = nil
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
            && ownerAvatarURL == other.ownerAvatarURL && ownerMid == other.ownerMid
            && codecs == other.codecs && videoWidth == other.videoWidth && videoHeight == other.videoHeight
            && addedAt == other.addedAt && bvid == other.bvid
            && partTitle == other.partTitle && seasonTitle == other.seasonTitle
            && hasOfflineDanmaku == other.hasOfflineDanmaku && hasOfflineSubtitles == other.hasOfflineSubtitles
            && (onOpenOwner == nil) == (other.onOpenOwner == nil)
            && (onOpenOriginal == nil) == (other.onOpenOriginal == nil)
            && canExport == other.canExport && (onExport == nil) == (other.onExport == nil)
            && sleepTimerOption == other.sleepTimerOption && sleepTimerBadge == other.sleepTimerBadge
            && (onSelectSleepTimer == nil) == (other.onSelectSleepTimer == nil)
            && deleteAfterWatching == other.deleteAfterWatching
            && (onToggleDeleteAfterWatching == nil) == (other.onToggleDeleteAfterWatching == nil)
            && canDeleteLocal == other.canDeleteLocal && (onDeleteLocal == nil) == (other.onDeleteLocal == nil)
            && orderOption == other.orderOption
            && playlistQueue?.kind == other.playlistQueue?.kind && playlistQueue?.currentIndex == other.playlistQueue?.currentIndex
            && playlistQueue?.totalCount == other.playlistQueue?.totalCount
            && otherDownloads.isEmpty == other.otherDownloads.isEmpty
            && (onPlayAllDownloads == nil) == (other.onPlayAllDownloads == nil)
    }

    var identityKey: String {
        "\(bvid)|\(title)|\(fileSizeBytes)|\(partTitle ?? "")"
    }
}

@MainActor
final class OfflineMetadataController: UITableViewController {
    private static let cardFill = UIColor.white.withAlphaComponent(0.06)
    private static let cardBorder = UIColor.white.withAlphaComponent(0.08)
    private static let discoveryColumns = 2

    private let header = UIStackView()
    private let titleRow = UIControl()
    private let heading = UILabel()
    private let chevronView = UIImageView()
    private let metaLine = UILabel()
    private let specsCard = UIStackView()

    private let authorRow = UIStackView()
    private let profileControl = UIButton(type: .custom)
    private let avatarView = UIImageView()
    private var avatarRequest: UIKitCoverPipeline.CoverRequest?
    private let owner = UILabel()
    let originalButton = DetailActionPillControl(frame: .zero)

    private let actionScroll = UIScrollView()
    private let actionButtons = UIStackView()
    let exportButton = DetailActionPillControl(frame: .zero)
    let sleepTimerButton = DetailActionPillControl(frame: .zero)
    let deleteAfterButton = DetailActionPillControl(frame: .zero)
    let deleteLocalButton = DetailActionPillControl(frame: .zero)

    private let sectionCard = UIStackView()
    private let controls = UIStackView()
    private let queueTitle = UILabel()
    private let queueName = UILabel()
    private let trailingControls = UIStackView()
    let orderMenuButton = UIButton(type: .system)
    let edit = UIButton(type: .system)
    let playAllButton = UIButton(type: .system)
    private let hint = UILabel()

    private var data: OfflineMetadata?
    private var lastIdentityKey: String?
    private var isDetailsExpanded = false
    private var pendingScroll: String?
    private var headerNeedsMeasure = true
    private var queue: PlaybackQueueContext? { data?.playlistQueue }
    private var showsQueueRows: Bool { (queue?.totalCount ?? 0) > 1 }
    private var showsDiscoveryRows: Bool { !showsQueueRows && !(data?.otherDownloads.isEmpty ?? true) }
    private var editable: Bool { queue?.isMutableQueue == true && (queue?.totalCount ?? 0) > 1 }
    private var contentHorizontalInset: CGFloat { data?.isSplit == true ? 20 : AppSpacing.l }

    var isSpecCardExpanded: Bool { isDetailsExpanded }

    init() { super.init(style: .plain) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.estimatedRowHeight = 76
        tableView.rowHeight = UITableView.automaticDimension
        tableView.register(PlaylistDrawerCell.self, forCellReuseIdentifier: "offline")
        tableView.register(OfflineDiscoveryGridRowCell.self, forCellReuseIdentifier: OfflineDiscoveryGridRowCell.reuseID)
        tableView.showsVerticalScrollIndicator = true
        tableView.alwaysBounceVertical = true
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: AppSpacing.l, right: 0)
        if #available(iOS 26.0, *) {
            tableView.topEdgeEffect.isHidden = true
        }
        tableView.tintColor = .biliAccent

        header.axis = .vertical
        header.spacing = 0
        header.isLayoutMarginsRelativeArrangement = true
        header.insetsLayoutMarginsFromSafeArea = false

        // 1. Expandable title row (matching UIKitVideoTitleStatsCell)
        heading.textColor = .label
        heading.numberOfLines = 2
        heading.lineBreakMode = .byTruncatingTail
        heading.lineBreakStrategy = .pushOut
        heading.adjustsFontForContentSizeCategory = true
        heading.isUserInteractionEnabled = false
        heading.translatesAutoresizingMaskIntoConstraints = false

        chevronView.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        chevronView.tintColor = .tertiaryLabel
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        titleRow.accessibilityIdentifier = "offlinePlayer.titleToggle"
        titleRow.isAccessibilityElement = true
        titleRow.accessibilityTraits = [.header, .button]
        titleRow.addTarget(self, action: #selector(handleToggleDetails), for: .touchUpInside)
        titleRow.addSubview(heading)
        titleRow.addSubview(chevronView)
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: titleRow.topAnchor),
            heading.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            heading.bottomAnchor.constraint(equalTo: titleRow.bottomAnchor),
            heading.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            chevronView.trailingAnchor.constraint(equalTo: titleRow.trailingAnchor),
            chevronView.topAnchor.constraint(equalTo: heading.topAnchor, constant: 5),
            chevronView.widthAnchor.constraint(equalToConstant: 14),
            chevronView.heightAnchor.constraint(equalToConstant: 14),
        ])

        metaLine.textColor = .secondaryLabel
        metaLine.numberOfLines = 0
        metaLine.adjustsFontForContentSizeCategory = true

        // Expandable local tech specs card
        specsCard.axis = .vertical
        specsCard.spacing = 6
        specsCard.isLayoutMarginsRelativeArrangement = true
        specsCard.directionalLayoutMargins = .init(top: 10, leading: 12, bottom: 10, trailing: 12)
        specsCard.backgroundColor = Self.cardFill
        specsCard.layer.cornerRadius = AppRadius.card
        specsCard.layer.cornerCurve = .continuous
        specsCard.layer.borderWidth = AppStroke.hairlineWidth
        specsCard.layer.borderColor = Self.cardBorder.cgColor
        specsCard.isHidden = true

        // 2. Author row (matching UIKitVideoCreatorActionsCell)
        avatarView.contentMode = .scaleAspectFill
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .secondaryLabel
        avatarView.layer.cornerRadius = 19
        avatarView.layer.borderWidth = AppStroke.hairlineWidth
        avatarView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
        avatarView.clipsToBounds = true
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 38),
            avatarView.heightAnchor.constraint(equalToConstant: 38),
        ])

        owner.textColor = .label
        owner.numberOfLines = 1
        owner.lineBreakMode = .byTruncatingTail
        owner.adjustsFontForContentSizeCategory = true
        owner.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let profileStack = UIStackView(arrangedSubviews: [avatarView, owner])
        profileStack.axis = .horizontal
        profileStack.alignment = .center
        profileStack.spacing = 10
        profileStack.isUserInteractionEnabled = false
        profileStack.translatesAutoresizingMaskIntoConstraints = false
        profileControl.accessibilityIdentifier = "offlinePlayer.ownerProfile"
        profileControl.isAccessibilityElement = true
        profileControl.addSubview(profileStack)
        profileControl.addAction(UIAction { [weak self] _ in
            guard let self, let openOwner = self.data?.onOpenOwner else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            openOwner()
        }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            profileControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            profileStack.leadingAnchor.constraint(equalTo: profileControl.leadingAnchor),
            profileStack.trailingAnchor.constraint(equalTo: profileControl.trailingAnchor),
            profileStack.centerYAnchor.constraint(equalTo: profileControl.centerYAnchor),
        ])

        originalButton.accessibilityIdentifier = "offlinePlayer.openOriginal"
        originalButton.setHorizontalPill(true)
        originalButton.setContentHuggingPriority(.required, for: .horizontal)
        originalButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        originalButton.addAction(UIAction { [weak self] _ in self?.data?.onOpenOriginal?() }, for: .touchUpInside)

        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 10
        authorRow.addArrangedSubview(profileControl)
        authorRow.addArrangedSubview(originalButton)

        // 3. Horizontal scrollable capsule action strip (matching online detail action pills)
        actionScroll.showsHorizontalScrollIndicator = false
        actionScroll.alwaysBounceHorizontal = false
        actionScroll.contentInsetAdjustmentBehavior = .never
        actionScroll.delaysContentTouches = false
        actionScroll.clipsToBounds = false

        actionButtons.axis = .horizontal
        actionButtons.alignment = .center
        actionButtons.spacing = 8
        actionButtons.translatesAutoresizingMaskIntoConstraints = false

        exportButton.accessibilityIdentifier = "offlinePlayer.export"
        exportButton.addAction(UIAction { [weak self] _ in self?.data?.onExport?() }, for: .touchUpInside)

        sleepTimerButton.accessibilityIdentifier = "offlinePlayer.sleepTimer"
        sleepTimerButton.showsMenuAsPrimaryAction = true

        deleteAfterButton.accessibilityIdentifier = "offlinePlayer.deleteAfterWatching"
        deleteAfterButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.data?.onToggleDeleteAfterWatching?()
        }, for: .touchUpInside)

        deleteLocalButton.accessibilityIdentifier = "offlinePlayer.deleteLocal"
        deleteLocalButton.addAction(UIAction { [weak self] _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self?.confirmDeleteLocal()
        }, for: .touchUpInside)

        for button in [exportButton, sleepTimerButton, deleteAfterButton, deleteLocalButton] {
            button.setHorizontalPill(true)
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            actionButtons.addArrangedSubview(button)
        }

        actionScroll.addSubview(actionButtons)
        let contentGuide = actionScroll.contentLayoutGuide
        let frameGuide = actionScroll.frameLayoutGuide
        NSLayoutConstraint.activate([
            actionButtons.topAnchor.constraint(equalTo: contentGuide.topAnchor),
            actionButtons.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor),
            actionButtons.leadingAnchor.constraint(equalTo: contentGuide.leadingAnchor),
            actionButtons.trailingAnchor.constraint(equalTo: contentGuide.trailingAnchor),
            actionButtons.heightAnchor.constraint(equalTo: frameGuide.heightAnchor),
            actionScroll.heightAnchor.constraint(equalToConstant: ContentActionStyle.rowHeight),
        ])

        // 4. Queue card header / Discovery section header
        queueTitle.textColor = .label
        queueTitle.numberOfLines = 1
        queueTitle.lineBreakMode = .byTruncatingTail
        queueTitle.adjustsFontForContentSizeCategory = true
        queueTitle.accessibilityTraits.insert(.header)
        queueTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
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

        trailingControls.spacing = 8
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

        sectionCard.axis = .vertical
        sectionCard.spacing = 6
        sectionCard.isLayoutMarginsRelativeArrangement = true
        sectionCard.layer.cornerCurve = .continuous
        sectionCard.addArrangedSubview(controls)
        sectionCard.addArrangedSubview(hint)

        for subview in [titleRow, metaLine, specsCard, authorRow, actionScroll, sectionCard] {
            header.addArrangedSubview(subview)
        }
        header.setCustomSpacing(6, after: titleRow)
        header.setCustomSpacing(10, after: metaLine)
        header.setCustomSpacing(12, after: specsCard)
        header.setCustomSpacing(8, after: authorRow)
        header.setCustomSpacing(14, after: actionScroll)
        tableView.tableHeaderView = header

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (page: OfflineMetadataController, _) in page.renderHeader()
        }
    }

    @objc private func handleToggleDetails() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        toggleDetailsExpanded(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func toggleDetailsExpanded(animated: Bool = false) {
        isDetailsExpanded.toggle()
        renderHeader(animateChevron: animated)
        if animated {
            UIView.animate(
                withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.view.layoutIfNeeded()
            }
        }
    }

    private func confirmDeleteLocal() {
        guard let data, data.canDeleteLocal, let deleteAction = data.onDeleteLocal else { return }
        let title = String(localized: "Delete Offline Video?")
        let hasNextInQueue = showsQueueRows && queue?.isMutableQueue == true
        let message = hasNextInQueue
            ? String(localized: "This local copy will be removed and playback will advance to the next item in the queue.")
            : String(localized: "This local copy will be removed from your device.")
        let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Delete Local File"), style: .destructive) { _ in
            deleteAction()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = deleteLocalButton
            popover.sourceRect = deleteLocalButton.bounds
        }
        present(alert, animated: true)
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
        if lastIdentityKey != next.identityKey {
            lastIdentityKey = next.identityKey
            isDetailsExpanded = false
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

    private func pillSectionAction(_ title: String, symbol: String, accent: Bool = false) -> UIButton.Configuration {
        var config = UIButton.Configuration.filled()
        let font = UIKitFeedFont.font(for: .controlLabel, weight: .semibold, traitCollection: traitCollection)
        config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
        config.imagePadding = 4
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 6, leading: 10, bottom: 6, trailing: 10)
        config.baseForegroundColor = accent ? .biliAccent : .secondaryLabel
        config.baseBackgroundColor = accent
            ? UIColor.biliAccent.withAlphaComponent(0.14)
            : UIColor.white.withAlphaComponent(0.08)
        return config
    }

    private func buildSpecEntries(for data: OfflineMetadata) -> [(String, String)] {
        var rows: [(String, String)] = []
        if let season = data.seasonTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !season.isEmpty {
            rows.append((String(localized: "Series"), season))
        }
        if let part = data.partTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty, part != data.title {
            rows.append((String(localized: "Part"), part))
        }
        if let w = data.videoWidth, let h = data.videoHeight, w > 0, h > 0 {
            let text = data.qualityLabel.isEmpty ? "\(w) × \(h)" : "\(data.qualityLabel) (\(w) × \(h))"
            rows.append((String(localized: "Resolution"), text))
        } else if !data.qualityLabel.isEmpty {
            rows.append((String(localized: "Quality"), data.qualityLabel))
        }
        let codec = Self.displayCodec(data.codecs)
        if !codec.isEmpty {
            rows.append((String(localized: "Codec"), codec))
        }
        if data.fileSizeBytes > 0 {
            rows.append((String(localized: "File Size"), DownloadsView.byteString(data.fileSizeBytes)))
        }
        var extras: [String] = []
        if data.hasOfflineDanmaku { extras.append(String(localized: "Local Danmaku")) }
        if data.hasOfflineSubtitles { extras.append(String(localized: "Local Subtitles")) }
        if !extras.isEmpty {
            rows.append((String(localized: "Offline Tracks"), extras.joined(separator: " · ")))
        }
        if let addedAt = data.addedAt {
            rows.append((String(localized: "Downloaded"), addedAt.formatted(date: .abbreviated, time: .shortened)))
        }
        if !data.bvid.isEmpty {
            rows.append(("BV", data.bvid))
        }
        return rows
    }

    private static func displayCodec(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.contains("av01") || lower.contains("av1") { return "AV1" }
        if lower.contains("hev") || lower.contains("hvc") || lower.contains("hevc") || lower.contains("h265") { return "HEVC" }
        if lower.contains("avc") || lower.contains("h264") { return "H.264" }
        return trimmed
    }

    private func rebuildSpecsCard(_ entries: [(String, String)]) {
        for view in specsCard.arrangedSubviews {
            specsCard.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let keyFont = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
        let valFont = UIKitFeedFont.font(for: .libraryRowMeta, weight: .medium, traitCollection: traitCollection)
        for (key, value) in entries {
            let row = UIStackView()
            row.axis = .horizontal
            row.alignment = .firstBaseline
            row.spacing = 12
            let k = UILabel()
            k.text = key
            k.font = keyFont
            k.textColor = .secondaryLabel
            k.setContentHuggingPriority(.required, for: .horizontal)
            k.setContentCompressionResistancePriority(.required, for: .horizontal)
            let v = UILabel()
            v.text = value
            v.font = valFont
            v.textColor = .label
            v.textAlignment = .right
            v.numberOfLines = 0
            row.addArrangedSubview(k)
            row.addArrangedSubview(v)
            specsCard.addArrangedSubview(row)
        }
    }

    private func renderHeader(animateChevron: Bool = false) {
        guard let data else { return }
        headerNeedsMeasure = true
        let showQueue = showsQueueRows
        let showDiscovery = showsDiscoveryRows
        let showSection = showQueue || showDiscovery
        let inset = contentHorizontalInset
        header.directionalLayoutMargins = .init(
            top: inset,
            leading: inset,
            bottom: showQueue ? 0 : (showDiscovery ? 8 : inset),
            trailing: inset
        )

        // 1. Title + specs
        heading.font = UIKitFeedFont.font(for: .editorialTitle, weight: .bold, traitCollection: traitCollection)
        heading.text = data.title
        heading.numberOfLines = isDetailsExpanded ? 0 : 2
        titleRow.accessibilityLabel = data.title
        titleRow.accessibilityHint = isDetailsExpanded ? String(localized: "Show Less") : String(localized: "Show More")

        let targetTransform = isDetailsExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
        if animateChevron && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.86,
                initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.chevronView.transform = targetTransform
            }
        } else {
            chevronView.transform = targetTransform
        }

        let size = data.fileSizeBytes > 0 ? DownloadsView.byteString(data.fileSizeBytes) : ""
        let parts = [String(localized: "Offline"), data.qualityLabel, size].filter { !$0.isEmpty }
        metaLine.font = UIKitFeedFont.font(for: .screenStat, traitCollection: traitCollection)
        let line = NSMutableAttributedString(string: parts.joined(separator: "  ·  "))
        var spoken = parts
        for (available, symbol, name) in [
            (data.hasOfflineDanmaku, "text.bubble", String(localized: "Local Danmaku")),
            (data.hasOfflineSubtitles, "captions.bubble", String(localized: "Local Subtitles")),
        ] where available {
            spoken.append(name)
            if let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: metaLine.font)) {
                line.append(NSAttributedString(string: "  "))
                line.append(NSAttributedString(attachment: NSTextAttachment(image: icon.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal))))
            }
        }
        metaLine.attributedText = line
        metaLine.accessibilityLabel = spoken.joined(separator: ", ")

        let specEntries = buildSpecEntries(for: data)
        if isDetailsExpanded && !specEntries.isEmpty {
            rebuildSpecsCard(specEntries)
            specsCard.isHidden = false
        } else {
            specsCard.isHidden = true
        }

        // 2. Author row + trailing original button
        let hasOwner = !data.ownerName.isEmpty
        profileControl.isHidden = !hasOwner
        profileControl.isUserInteractionEnabled = hasOwner && data.onOpenOwner != nil
        profileControl.accessibilityTraits = data.onOpenOwner != nil ? .button : .staticText
        profileControl.accessibilityLabel = data.ownerName
        if hasOwner {
            owner.text = data.ownerName
            owner.font = UIKitFeedFont.font(for: .screenOwner, weight: .semibold, traitCollection: traitCollection)
            let placeholderName = data.isBangumi ? "tv.circle.fill" : "person.crop.circle.fill"
            let placeholder = UIImage(systemName: placeholderName)
            let avatarURL = data.ownerAvatarURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !avatarURL.isEmpty {
                UIKitCoverPipeline.apply(
                    to: avatarView,
                    request: UIKitCoverPipeline.avatarRequest(
                        urlString: avatarURL.httpsURL,
                        pointSize: 38,
                        scale: UIKitCoverPipeline.resolvedDisplayScale(for: avatarView)
                    ),
                    activeRequest: &avatarRequest,
                    placeholderImage: placeholder,
                    setsDefaultBackground: false
                )
            } else {
                UIKitCoverPipeline.cancel(on: avatarView, activeRequest: &avatarRequest, placeholderImage: placeholder)
            }
        }

        originalButton.isHidden = data.onOpenOriginal == nil
        if !originalButton.isHidden {
            let label = data.isBangumi ? String(localized: "Original Bangumi") : String(localized: "Original Video")
            originalButton.configure(
                icon: "arrow.up.forward.square", label: label,
                isActive: false, showsCaption: true, compact: false, accessibilityLabel: label
            )
        }
        authorRow.isHidden = profileControl.isHidden && originalButton.isHidden

        // 3. Capsule action bar
        func action(_ button: DetailActionPillControl, _ icon: String, _ title: String, active: Bool = false) {
            button.configure(icon: icon, label: title, isActive: active, showsCaption: true,
                             compact: false, accessibilityLabel: title)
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
            action(deleteAfterButton, armed ? "clock.badge.checkmark.fill" : "clock.badge.xmark",
                   armed ? String(localized: "Delete After: On") : String(localized: "Delete After"), active: armed)
            deleteAfterButton.accessibilityTraits = armed ? [.button, .selected] : .button
        }

        deleteLocalButton.isHidden = data.onDeleteLocal == nil
        deleteLocalButton.isEnabled = data.canDeleteLocal
        if !deleteLocalButton.isHidden {
            action(deleteLocalButton, "trash", String(localized: "Delete"))
        }

        let hasAnyAction = ![exportButton, sleepTimerButton, deleteAfterButton, deleteLocalButton].allSatisfy(\.isHidden)
        actionScroll.isHidden = !hasAnyAction

        // 4. Queue frosted card header OR Discovery section header
        sectionCard.isHidden = !showSection
        hint.isHidden = !isEditing

        if let queue, showQueue {
            sectionCard.backgroundColor = Self.cardFill
            sectionCard.layer.cornerRadius = AppRadius.card
            sectionCard.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            sectionCard.directionalLayoutMargins = .init(top: 14, leading: 14, bottom: 8, trailing: 14)

            queueTitle.font = UIKitFeedFont.font(for: .sectionTitle, weight: .semibold, traitCollection: traitCollection)
            queueTitle.text = String(format: String(localized: "Playback Queue %d / %d"), queue.displayIndex, queue.totalCount)
            let name = queue.offlineQueueName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            queueName.text = name
            queueName.isHidden = name.isEmpty || name == String(localized: "Offline Playlist") || name == "Offline"

            orderMenuButton.isHidden = false
            orderMenuButton.configuration = pillSectionAction(data.orderOption.label, symbol: data.orderOption.systemImage)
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
            let reorder = queue.reorderAction(isEditing: isEditing)
            edit.configuration = pillSectionAction(reorder.title, symbol: reorder.symbol, accent: true)
            playAllButton.isHidden = true
        } else if showDiscovery {
            sectionCard.backgroundColor = .clear
            sectionCard.layer.cornerRadius = 0
            sectionCard.directionalLayoutMargins = .init(top: 4, leading: 0, bottom: 4, trailing: 0)

            queueTitle.font = UIKitFeedFont.font(for: .sectionTitle, weight: .semibold, traitCollection: traitCollection)
            queueTitle.text = String(localized: "More Offline Videos")
            queueName.isHidden = true
            orderMenuButton.isHidden = true
            edit.isHidden = true
            playAllButton.isHidden = data.onPlayAllDownloads == nil
            if !playAllButton.isHidden {
                playAllButton.configuration = pillSectionAction(String(localized: "Play All"), symbol: "play.fill", accent: true)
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
            let sectionExtra = showsQueueRows ? CGFloat(28) : 0
            let available = width - header.layoutMargins.left - header.layoutMargins.right - sectionExtra
            let actionsWidth = ceil(trailingControls.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width)
            let labelWidth = ceil(max(queueTitle.intrinsicContentSize.width,
                                      queueName.isHidden ? 0 : queueName.intrinsicContentSize.width))
            let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
                || labelWidth + controls.spacing + actionsWidth > available - 4
            controls.axis = stacked ? .vertical : .horizontal
            controls.alignment = stacked ? .leading : .center
            controls.spacing = stacked ? 10 : 8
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

    private func applyQueueCardBackdrop(
        to cell: PlaylistDrawerCell, row: Int, total: Int, active: Bool, inset: CGFloat
    ) {
        cell.preservesExternalBackground = true
        let isLast = row == total - 1
        var config = UIBackgroundConfiguration.clear()
        config.customView = OfflineQueueCardRowBackdrop(
            inset: inset,
            fill: Self.cardFill,
            activeFill: active ? UIColor.biliAccent.withAlphaComponent(0.15) : nil,
            roundsBottom: isLast
        )
        cell.backgroundConfiguration = config
    }

    private func refreshVisibleRows() {
        guard let queue, showsQueueRows else { return }
        let inset = contentHorizontalInset
        for path in tableView.indexPathsForVisibleRows ?? [] where queue.items.indices.contains(path.row) {
            guard let cell = tableView.cellForRow(at: path) as? PlaylistDrawerCell else { continue }
            cell.configure(
                queue: queue, index: path.row, playing: data?.isPlaying == true,
                horizontalInset: inset + 12, roundedHighlight: true
            )
            applyQueueCardBackdrop(
                to: cell, row: path.row, total: queue.items.count,
                active: path.row == queue.currentIndex, inset: inset
            )
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if let queue, showsQueueRows {
            return queue.items.count
        }
        if showsDiscoveryRows {
            let count = data?.otherDownloads.count ?? 0
            return (count + Self.discoveryColumns - 1) / Self.discoveryColumns
        }
        return 0
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let inset = contentHorizontalInset
        if let queue, showsQueueRows {
            let dequeued = tableView.dequeueReusableCell(withIdentifier: "offline", for: path)
            guard let cell = dequeued as? PlaylistDrawerCell else { return dequeued }
            if queue.items.indices.contains(path.row) {
                cell.configure(queue: queue, index: path.row, playing: data?.isPlaying == true,
                               horizontalInset: inset + 12, roundedHighlight: true)
                applyQueueCardBackdrop(
                    to: cell, row: path.row, total: queue.items.count,
                    active: path.row == queue.currentIndex, inset: inset
                )
            }
            return cell
        }
        let dequeued = tableView.dequeueReusableCell(withIdentifier: OfflineDiscoveryGridRowCell.reuseID, for: path)
        guard let cell = dequeued as? OfflineDiscoveryGridRowCell else { return dequeued }
        if let items = data?.otherDownloads {
            let leftIndex = path.row * Self.discoveryColumns
            let rightIndex = leftIndex + 1
            let left = items.indices.contains(leftIndex) ? items[leftIndex] : nil
            let right = items.indices.contains(rightIndex) ? items[rightIndex] : nil
            cell.configure(left: left, right: right, inset: inset) { [weak self] id in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self?.data?.onSelectOtherDownload?(id)
            }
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
        let index = path.row * Self.discoveryColumns
        if showsDiscoveryRows, let items = data?.otherDownloads, items.indices.contains(index) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            data?.onSelectOtherDownload?(items[index].id)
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
        UIKitCoverPipeline.cancel(on: avatarView, activeRequest: &avatarRequest)
        data = nil
        pendingScroll = nil
        tableView.delegate = nil
        tableView.dataSource = nil
    }
}

@MainActor
private final class OfflineQueueCardRowBackdrop: UIView {
    private let card = UIView()
    private let highlight = UIView()
    private let inset: CGFloat
    private let roundsBottom: Bool

    init(inset: CGFloat, fill: UIColor, activeFill: UIColor?, roundsBottom: Bool) {
        self.inset = inset
        self.roundsBottom = roundsBottom
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        card.backgroundColor = fill
        card.layer.cornerCurve = .continuous
        card.layer.cornerRadius = roundsBottom ? AppRadius.card : 0
        card.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        addSubview(card)

        highlight.isHidden = activeFill == nil
        highlight.backgroundColor = activeFill ?? .clear
        highlight.layer.cornerCurve = .continuous
        highlight.layer.cornerRadius = 11
        card.addSubview(highlight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(0, bounds.width - 2 * inset)
        let cardHeight = bounds.height
        card.frame = CGRect(x: inset, y: 0, width: width, height: cardHeight)
        let bottomPad: CGFloat = roundsBottom ? 6 : 2
        highlight.frame = CGRect(x: 6, y: 2, width: max(0, width - 12), height: max(0, cardHeight - 2 - bottomPad))
    }
}

@MainActor
private final class OfflineDiscoveryCardView: UIControl {
    private let cover = UIKitCoverBoxView()
    private let durationPill = UILabel()
    private let metaPill = UILabel()
    private let progressTrack = UIView()
    private let progressBar = UIView()
    private var progressWidth: NSLayoutConstraint!
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var itemID: String?
    private var onTap: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityTraits = .button
        isAccessibilityElement = true

        cover.isUserInteractionEnabled = false
        cover.translatesAutoresizingMaskIntoConstraints = false
        cover.configureStyle(cornerRadius: AppRadius.card, scrim: .cardBottom, showsBorder: true)

        durationPill.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        )
        durationPill.textColor = .white
        durationPill.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        durationPill.layer.cornerRadius = AppRadius.badge
        durationPill.layer.cornerCurve = .continuous
        durationPill.clipsToBounds = true
        durationPill.translatesAutoresizingMaskIntoConstraints = false

        metaPill.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        )
        metaPill.textColor = UIColor.white.withAlphaComponent(0.92)
        metaPill.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        metaPill.layer.cornerRadius = AppRadius.badge
        metaPill.layer.cornerCurve = .continuous
        metaPill.clipsToBounds = true
        metaPill.translatesAutoresizingMaskIntoConstraints = false

        progressTrack.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        progressTrack.isHidden = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressBar.backgroundColor = .biliAccent
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressBar)
        progressWidth = progressBar.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.001)

        cover.addSubview(metaPill)
        cover.addSubview(durationPill)
        cover.addSubview(progressTrack)

        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.isUserInteractionEnabled = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(cover)
        addSubview(titleLabel)
        addSubview(subtitleLabel)

        let aspect = cover.heightAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 9.0 / 16.0)
        aspect.priority = .init(999)
        NSLayoutConstraint.activate([
            cover.topAnchor.constraint(equalTo: topAnchor),
            cover.leadingAnchor.constraint(equalTo: leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: trailingAnchor),
            aspect,

            metaPill.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 6),
            metaPill.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -6),
            metaPill.trailingAnchor.constraint(lessThanOrEqualTo: durationPill.leadingAnchor, constant: -6),

            durationPill.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -6),
            durationPill.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -6),

            progressTrack.leadingAnchor.constraint(equalTo: cover.leadingAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: cover.trailingAnchor),
            progressTrack.bottomAnchor.constraint(equalTo: cover.bottomAnchor),
            progressTrack.heightAnchor.constraint(equalToConstant: 2.5),
            progressBar.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressBar.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressBar.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressWidth,

            titleLabel.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])

        addAction(UIAction { [weak self] _ in
            guard let self, let id = self.itemID else { return }
            self.onTap?(id)
        }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            let apply = {
                self.alpha = self.isHighlighted ? 0.72 : 1
                self.transform = self.isHighlighted && !UIAccessibility.isReduceMotionEnabled
                    ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
            if !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
            } else {
                apply()
            }
        }
    }

    func configure(_ item: OfflineDiscoveryItem?, onTap: @escaping (String) -> Void) {
        self.onTap = onTap
        guard let item else {
            itemID = nil
            isHidden = true
            isUserInteractionEnabled = false
            cover.resetCover()
            return
        }
        itemID = item.id
        isHidden = false
        isUserInteractionEnabled = true

        if !item.coverURL.isEmpty {
            cover.setCover(request: UIKitCoverPipeline.request(
                urlString: item.coverURL, drawnBox: CGSize(width: 240, height: 135),
                scale: UIKitCoverPipeline.resolvedDisplayScale(for: cover)
            ))
        } else {
            cover.resetCover()
        }

        let durationText = item.durationSeconds > 0 ? FormatUtils.duration(item.durationSeconds) : nil
        durationPill.text = durationText.map { " \($0) " }
        durationPill.isHidden = durationText == nil

        let sizeText = item.fileSizeBytes > 0 ? DownloadsView.byteString(item.fileSizeBytes) : ""
        let spec = [item.quality, sizeText].filter { !$0.isEmpty }.joined(separator: " · ")
        metaPill.text = spec.isEmpty ? nil : " \(spec) "
        metaPill.isHidden = spec.isEmpty

        if let progress = item.progress, progress > 0.01 {
            let clamped = min(1, max(0.01, progress))
            progressTrack.isHidden = false
            progressWidth.isActive = false
            progressWidth = progressBar.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: clamped)
            progressWidth.isActive = true
        } else {
            progressTrack.isHidden = true
        }

        titleLabel.font = UIKitFeedFont.font(for: .libraryRowTitle, traitCollection: traitCollection)
        titleLabel.text = item.title
        subtitleLabel.font = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
        subtitleLabel.text = item.subtitle
        subtitleLabel.isHidden = item.subtitle.isEmpty
        accessibilityLabel = [item.title, item.subtitle, spec, durationText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func reset() {
        itemID = nil
        onTap = nil
        cover.resetCover()
    }
}

@MainActor
private final class OfflineDiscoveryGridRowCell: UITableViewCell {
    static let reuseID = "offline.discovery.grid"
    private let row = UIStackView()
    private let leftCard = OfflineDiscoveryCardView()
    private let rightCard = OfflineDiscoveryCardView()
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingConstraint: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        contentView.insetsLayoutMarginsFromSafeArea = false
        contentView.preservesSuperviewLayoutMargins = false

        row.axis = .horizontal
        row.alignment = .top
        row.distribution = .fillEqually
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(leftCard)
        row.addArrangedSubview(rightCard)
        contentView.addSubview(row)

        leadingConstraint = row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: AppSpacing.l)
        trailingConstraint = row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -AppSpacing.l)
        let bottom = row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        bottom.priority = .init(999)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            bottom,
            leadingConstraint,
            trailingConstraint,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        left: OfflineDiscoveryItem?, right: OfflineDiscoveryItem?, inset: CGFloat,
        onSelect: @escaping (String) -> Void
    ) {
        if leadingConstraint.constant != inset {
            leadingConstraint.constant = inset
            trailingConstraint.constant = -inset
        }
        leftCard.configure(left, onTap: onSelect)
        rightCard.configure(right, onTap: onSelect)
        // Keep the right slot occupying equal width when odd count, without stealing accessibility or touches.
        if right == nil {
            rightCard.isHidden = false
            rightCard.alpha = 0
            rightCard.isUserInteractionEnabled = false
            rightCard.isAccessibilityElement = false
        } else {
            rightCard.alpha = 1
            rightCard.isAccessibilityElement = true
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        leftCard.reset()
        rightCard.reset()
    }
}
