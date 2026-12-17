import UIKit

enum DownloadsTaskAction: Equatable {
    case pause, resume, retry, details(String), cancel

    var title: String {
        switch self {
        case .pause: String(localized: "Pause")
        case .resume: String(localized: "Resume")
        case .retry: String(localized: "Retry")
        case .details: String(localized: "View Details")
        case .cancel: String(localized: "Cancel")
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .pause: String(localized: "Pause download")
        case .resume: String(localized: "Resume download")
        case .retry: String(localized: "Retry download")
        case .details, .cancel: title
        }
    }

    var symbol: String {
        switch self {
        case .pause: "pause.fill"
        case .resume: "play.fill"
        case .retry: "arrow.clockwise"
        case .details: "exclamationmark.circle"
        case .cancel: "xmark"
        }
    }
}

struct DownloadsTaskProgress {
    let fraction: Double?
    let left: String
    let right: String
    let bytes: String?
    let showsSpinner: Bool
    let showsClock: Bool
    let error: String?

    @MainActor
    init(_ task: DownloadManager.ActiveDownload) {
        if case .failed(let message) = task.phase { error = message } else { error = nil }
        fraction = error == nil ? task.fraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } : nil
        showsClock = task.phase == .queued
        showsSpinner = fraction == nil && task.phase.isActivelyRunning
        left = downloadRowLeftSlot(fraction: fraction, phase: task.phase)
        let speed: String?
        if task.phase.isActivelyRunning, let value = task.speedBytesPerSecond, value.isFinite, value >= 0 {
            let rounded = value.rounded()
            let readable = rounded >= Double(Int64.max) ? Int64.max : Int64(rounded)
            speed = "\(DownloadsView.byteString(readable))/s"
        } else {
            speed = nil
        }
        right = downloadRowRightSlot(fraction: fraction, phase: task.phase, formattedSpeed: speed)
        let transferred = max(0, task.bytesTransferred)
        if error != nil {
            bytes = nil
        } else if let expected = task.expectedBytes, expected > 0 {
            bytes = "\(DownloadsView.byteString(min(transferred, expected))) / \(DownloadsView.byteString(expected))"
        } else {
            bytes = transferred > 0 ? DownloadsView.byteString(transferred) : nil
        }
    }
}

extension DownloadManager.ActiveDownload {
    func matchesDownloadsQuery(_ query: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query)
            || ownerName.localizedCaseInsensitiveContains(query)
    }

    var downloadsActions: [DownloadsTaskAction] {
        switch phase {
        case .failed(let message): [.retry, .details(message), .cancel]
        case .paused: [.resume, .cancel]
        default: [.pause, .cancel]
        }
    }
}

final class DownloadsTaskCard: UIView, UIContextMenuInteractionDelegate {
    private let cover = UIKitCoverBoxView()
    private let duration = UIKitDurationBadge()
    private let title = UILabel()
    private let owner = UILabel()
    private let clock = UIImageView(image: UIImage(systemName: "clock"))
    private let left = UILabel()
    private let right = UILabel()
    private let bytes = UILabel()
    private let status = UIStackView()
    private let metadata = UIStackView()
    private let details = UIStackView()
    private let heading = UIStackView()
    private let transfer = UIStackView()
    let progress = UIProgressView(progressViewStyle: .default)
    let spinner = UIActivityIndicatorView(style: .medium)
    let failure = UIButton(type: .system)
    private let failureTitle = UILabel()
    let failureReason = UILabel()
    let primary = UIButton(type: .system)
    let more = UIButton(type: .system)
    private var task: DownloadManager.ActiveDownload?
    private var presentation: CoverPresentation?
    private var accent: UIColor?
    private var measuredLayout: CardLayout?
    var onAction: ((String, DownloadsTaskAction) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.configureStyle(cornerRadius: AppRadius.thumbnail, scrim: .none, showsBorder: false)
        duration.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(duration)
        addSubview(cover)
        addSubview(heading)
        addSubview(details)
        addSubview(more)
        title.numberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        owner.textColor = .secondaryLabel
        clock.tintColor = .secondaryLabel
        clock.isAccessibilityElement = false
        clock.setContentHuggingPriority(.required, for: .horizontal)
        left.textColor = .label
        right.textColor = .secondaryLabel
        right.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bytes.textColor = .secondaryLabel
        for label in [left, right, bytes] { label.numberOfLines = 0 }
        left.accessibilityIdentifier = "downloads.task.progress"
        right.accessibilityIdentifier = "downloads.task.rateOrPhase"
        bytes.accessibilityIdentifier = "downloads.task.bytes"
        progress.isAccessibilityElement = false
        spinner.hidesWhenStopped = true
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        status.spacing = AppSpacing.xs
        status.alignment = .center
        status.addArrangedSubview(left)
        status.addArrangedSubview(right)
        metadata.spacing = AppSpacing.xs
        metadata.alignment = .center
        metadata.addArrangedSubview(clock)
        metadata.addArrangedSubview(spinner)
        metadata.addArrangedSubview(status)
        heading.axis = .vertical
        heading.spacing = AppSpacing.xs
        heading.addArrangedSubview(title)
        heading.addArrangedSubview(owner)
        transfer.axis = .vertical
        transfer.spacing = AppSpacing.tight
        for view in [metadata, progress, bytes, failure] { transfer.addArrangedSubview(view) }
        details.addArrangedSubview(transfer)
        details.addArrangedSubview(primary)
        primary.setContentHuggingPriority(.init(999), for: .horizontal)
        primary.setContentCompressionResistancePriority(.init(999), for: .horizontal)
        let minimumFailureHeight = failure.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimumFailureHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            primary.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            minimumFailureHeight,
            duration.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -5),
            duration.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -5),
        ])
        more.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        more.tintColor = .secondaryLabel
        more.accessibilityLabel = String(localized: "Download actions")
        more.showsMenuAsPrimaryAction = true
        addInteraction(UIContextMenuInteraction(delegate: self))
        primary.addAction(UIAction { [weak self] _ in
            guard let self, let action = self.task?.downloadsActions.first else { return }
            self.performAction(action)
        }, for: .touchUpInside)
        failureTitle.text = String(localized: "Download Failed")
        failureTitle.textColor = .systemRed
        failureReason.textColor = .secondaryLabel
        for label in [failureTitle, failureReason] {
            label.numberOfLines = 0
            label.isAccessibilityElement = false
        }
        let warning = UIImageView(image: UIImage(systemName: "exclamationmark.circle.fill"))
        warning.tintColor = .systemRed
        warning.setContentHuggingPriority(.required, for: .horizontal)
        let headline = UIStackView(arrangedSubviews: [warning, failureTitle])
        headline.spacing = AppSpacing.xs
        headline.alignment = .center
        let message = UIStackView(arrangedSubviews: [headline, failureReason])
        message.axis = .vertical
        message.spacing = AppSpacing.xs
        message.isUserInteractionEnabled = false
        message.translatesAutoresizingMaskIntoConstraints = false
        failure.addSubview(message)
        // The transfer stack collapses this button to zero height for healthy tasks.
        let messageBottom = message.bottomAnchor.constraint(equalTo: failure.bottomAnchor)
        messageBottom.priority = .init(999)
        NSLayoutConstraint.activate([
            message.leadingAnchor.constraint(equalTo: failure.leadingAnchor),
            message.trailingAnchor.constraint(equalTo: failure.trailingAnchor),
            message.topAnchor.constraint(equalTo: failure.topAnchor),
            messageBottom,
        ])
        failure.accessibilityHint = String(localized: "View Details")
        failure.addAction(UIAction { [weak self] _ in
            guard let self, case .failed(let message) = self.task?.phase else { return }
            self.performAction(.details(message))
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self,
                                 UITraitUserInterfaceStyle.self]) { (view: DownloadsTaskCard, _) in
            view.updateStyle()
        }
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateStyle() {
        applyDownloadsCardStyle()
        title.font = UIKitFeedFont.font(for: .libraryRowTitle, weight: .semibold, traitCollection: traitCollection)
        title.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        owner.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        owner.font = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
        clock.preferredSymbolConfiguration = .init(textStyle: .caption2)
        left.font = UIKitFeedFont.font(for: .libraryRowMeta, weight: .semibold, monospacedDigit: true, traitCollection: traitCollection)
        right.font = UIKitFeedFont.font(for: .libraryRowMeta, monospacedDigit: true, traitCollection: traitCollection)
        bytes.font = UIKitFeedFont.font(for: .libraryRowFooter, monospacedDigit: true, traitCollection: traitCollection)
        failureTitle.font = UIKitFeedFont.font(for: .libraryRowMeta, weight: .semibold, traitCollection: traitCollection)
        failureReason.font = UIKitFeedFont.font(for: .libraryRowMeta, traitCollection: traitCollection)
        if let task { updateBadges(task) }
        measuredLayout = nil
        setNeedsLayout()
    }

    private func updateBadges(_ task: DownloadManager.ActiveDownload) {
        duration.configure(duration: task.durationSeconds, font: UIKitFeedFont.font(
            for: .overlayBadge, weight: .medium, monospacedDigit: true, traitCollection: traitCollection
        ))
        owner.text = [task.qualityLabel, task.ownerName].filter { !$0.isEmpty }.joined(separator: "  ")
        owner.isHidden = owner.text?.isEmpty != false
    }

    func configure(_ item: DownloadManager.ActiveDownload, presentation: CoverPresentation, accent: UIColor) {
        let previous = task
        let tintChanged = self.accent != accent
        guard previous != item || self.presentation != presentation || tintChanged else { return }
        task = item
        self.presentation = presentation
        self.accent = accent
        if previous?.title != item.title { title.text = item.title }
        if previous?.qualityLabel != item.qualityLabel || previous?.durationSeconds != item.durationSeconds ||
            previous?.ownerName != item.ownerName {
            updateBadges(item)
        }
        let state = DownloadsTaskProgress(item)
        progress.isHidden = state.fraction == nil
        progress.progress = Float(state.fraction ?? 0)
        progress.progressTintColor = item.phase.isActivelyRunning ? accent : .secondaryLabel
        progress.trackTintColor = .tertiarySystemFill
        spinner.color = accent
        if state.showsSpinner { spinner.startAnimating() } else { spinner.stopAnimating() }
        clock.isHidden = !state.showsClock
        metadata.isHidden = state.error != nil
        left.text = item.fractionIsEstimated && state.fraction != nil ? "≈ " + state.left : state.left
        left.accessibilityLabel = left.text
        left.accessibilityValue = state.fraction != nil && state.right != downloadPhaseWord(item.phase)
            ? downloadPhaseWord(item.phase) : nil
        right.text = state.right
        right.isHidden = state.right.isEmpty
        bytes.text = state.bytes
        bytes.isHidden = state.bytes == nil
        if previous?.downloadsActions != item.downloadsActions || previous?.id != item.id || tintChanged {
            updateActions(item, accent: accent, error: state.error)
        }
        measuredLayout = nil
        setNeedsLayout()
    }

    private func updateActions(_ item: DownloadManager.ActiveDownload, accent: UIColor, error: String?) {
        let actions = item.downloadsActions
        guard let action = actions.first else { return }
        var config: UIButton.Configuration = item.phase.isResumable ? .filled() : .tinted()
        config.buttonSize = .medium
        config.cornerStyle = .capsule
        config.baseBackgroundColor = accent
        if !item.phase.isResumable { config.baseForegroundColor = accent }
        config.imagePadding = AppSpacing.xs
        config.title = action.title
        config.image = UIImage(systemName: action.symbol)
        primary.configuration = config
        primary.accessibilityLabel = action.accessibilityLabel
        failure.isHidden = error == nil
        failureReason.text = error
        failure.accessibilityLabel = error.map { [String(localized: "Download Failed"), $0].joined(separator: ", ") }
        let id = item.id
        more.menu = UIMenu(children: actions.map { action in
            let entry = UIAction(title: action.title, image: UIImage(systemName: action.symbol),
                                 attributes: action == .cancel ? .destructive : []) { [weak self] _ in
                guard self?.task?.id == id else { return }
                self?.performAction(action)
            }
            entry.accessibilityLabel = action.accessibilityLabel
            return entry
        })
    }

    private func performAction(_ action: DownloadsTaskAction) {
        guard let task, task.downloadsActions.contains(action) else { return }
        onAction?(task.id, action)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in self?.more.menu }
    }

    func detach() {
        task = nil
        onAction = nil
        more.menu = nil
        spinner.stopAnimating()
        cover.resetCover()
    }

    private struct CardLayout {
        let size: CGSize
        let cover: CGRect
        let heading: CGRect
        let details: CGRect
    }

    private func layout(width: CGFloat) -> CardLayout {
        if let measuredLayout, measuredLayout.size.width == width { return measuredLayout }
        let inset = AppSpacing.m
        let content = max(1, width - inset * 2)
        let titleArea = max(1, content - DownloadsView.trailingMenuTitleInset)
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let gap = RowGeometry.coverToTextSpacing
        let coverWidth = min(titleArea, min(124, max(72, floor(content * 0.32))))
        let image = presentation?.size(width: coverWidth) ?? .zero
        let vertical = accessible || titleArea - image.width - gap < 96
        let textOffset = vertical ? 0 : image.width + gap
        let textWidth = vertical ? content : max(1, titleArea - textOffset)
        func height(_ view: UIView, _ width: CGFloat) -> CGFloat {
            ceil(view.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
        }
        let textHeight = height(heading, textWidth)
        let textTop = vertical ? image.height + AppSpacing.s : max(0, (image.height - textHeight) / 2)
        let bodyTop = inset + max(image.height, textTop + textHeight) + AppSpacing.m
        let actionWidth = primary.intrinsicContentSize.width
        let stacked = accessible || content - actionWidth - AppSpacing.m < (failure.isHidden ? 142 : 180)
        details.axis = stacked ? .vertical : .horizontal
        details.spacing = stacked ? AppSpacing.s : AppSpacing.m
        details.alignment = stacked ? .fill : .center
        let available = stacked ? content : content - actionWidth - details.spacing
        let iconWidth: CGFloat = clock.isHidden && !spinner.isAnimating ? 0 : 24
        let wrap = !right.isHidden && left.intrinsicContentSize.width + right.intrinsicContentSize.width
            + status.spacing + iconWidth > available
        status.axis = wrap ? .vertical : .horizontal
        status.alignment = wrap ? .leading : .center
        let transferHeight = height(details, content)
        let result = CardLayout(
            size: CGSize(width: width, height: ceil(bodyTop + transferHeight + inset)),
            cover: CGRect(origin: CGPoint(x: inset, y: inset), size: image),
            heading: CGRect(x: inset + textOffset, y: inset + textTop, width: textWidth, height: textHeight),
            details: CGRect(x: inset, y: bodyTop, width: content, height: transferHeight)
        )
        measuredLayout = result
        return result
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { layout(width: size.width).size }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let task, let presentation, bounds.width > 0 else { return }
        let geometry = layout(width: bounds.width)
        let image = geometry.cover.size
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func frame(_ rect: CGRect) -> CGRect {
            guard rtl else { return rect }
            return CGRect(x: bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
        }
        cover.frame = frame(geometry.cover)
        heading.frame = frame(geometry.heading)
        details.frame = geometry.details
        more.frame = CGRect(x: rtl ? 0 : bounds.width - 44, y: 0, width: 44, height: 44)
        cover.setCover(request: UIKitCoverPipeline.request(
            sources: VideoCoverSources(widescreen: task.coverURL), drawnBox: image,
            presentation: presentation, scale: traitCollection.displayScale
        ))
    }
}

/// A non-scrolling grid: the downloads page owns scrolling and pull-to-refresh.
final class DownloadsActiveSection: UIView {
    var columnGap = DownloadsView.gridHorizontalHalfGap * 2 {
        didSet { if columnGap != oldValue { setNeedsLayout() } }
    }
    var columnCount: Int? {
        didSet { if oldValue != columnCount { setNeedsLayout() } }
    }
    private let heading = UILabel()
    private let count = UILabel()
    private var cards: [String: DownloadsTaskCard] = [:]
    private var ordered: [DownloadsTaskCard] = []
    var onAction: ((String, DownloadsTaskAction) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        heading.text = String(localized: "Downloading")
        heading.accessibilityTraits.insert(.header)
        heading.textColor = .label
        count.textColor = .secondaryLabel
        addSubview(heading)
        addSubview(count)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (view: DownloadsActiveSection, _) in view.updateFonts()
        }
        updateFonts()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateFonts() {
        heading.font = UIKitFeedFont.font(for: .libraryRowTitle, weight: .semibold, traitCollection: traitCollection)
        count.font = UIKitFeedFont.font(for: .libraryRowMeta, weight: .semibold,
                                      monospacedDigit: true, traitCollection: traitCollection)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func configure(_ tasks: [DownloadManager.ActiveDownload], presentation: CoverPresentation, accent: UIColor) {
        let ids = Set(tasks.map(\.id))
        for (id, card) in cards where !ids.contains(id) {
            card.detach()
            card.removeFromSuperview()
            cards[id] = nil
        }
        ordered = tasks.map { task in
            let card = cards[task.id] ?? DownloadsTaskCard()
            if card.superview == nil {
                cards[task.id] = card
                addSubview(card)
                card.onAction = { [weak self] id, action in self?.onAction?(id, action) }
            }
            card.configure(task, presentation: presentation, accent: accent)
            return card
        }
        count.text = String(tasks.count)
        isHidden = tasks.isEmpty
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func detach() {
        onAction = nil
        for card in ordered { card.detach() }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        layout(width: size.width, apply: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = layout(width: bounds.width, apply: true)
    }

    private func layout(width: CGFloat, apply: Bool) -> CGSize {
        guard width > 0, !ordered.isEmpty else { return .zero }
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let titleWidth = min(heading.intrinsicContentSize.width, max(1, width - count.intrinsicContentSize.width - AppSpacing.s))
        let headerHeight = ceil(heading.font.lineHeight)
        if apply {
            let tail = count.intrinsicContentSize.width
            heading.frame = CGRect(x: rtl ? width - titleWidth : 0, y: 0, width: titleWidth, height: headerHeight)
            let offset = titleWidth + AppSpacing.s
            count.frame = CGRect(x: rtl ? width - offset - tail : offset, y: 0, width: tail, height: headerHeight)
        }
        let gap = columnGap
        let columns = columnCount ?? FeedColumnPolicy.columnCount(.videoRow, availableWidth: width + gap)
        let column = FeedColumnPolicy.columnWidth(availableWidth: width, count: columns, spacing: gap)
        var y = headerHeight + AppSpacing.s
        var rowHeight: CGFloat = 0
        for (index, card) in ordered.enumerated() {
            let slot = index % columns
            if slot == 0, index > 0 {
                y += rowHeight + DownloadsView.gridVerticalHalfGap * 2
                rowHeight = 0
            }
            let size = card.sizeThatFits(CGSize(width: column, height: .greatestFiniteMagnitude))
            if apply {
                let x = CGFloat(rtl ? columns - 1 - slot : slot) * (column + gap)
                card.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            }
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }
}
