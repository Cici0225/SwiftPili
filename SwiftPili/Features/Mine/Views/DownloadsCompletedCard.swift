import UIKit

enum DownloadsRowAction: Equatable {
    case open, select, expand, queue, space, export, redownload, delete, deleteGroup, archive
}

final class DownloadsCompletedCard: UIView, UIContextMenuInteractionDelegate {
    let primary = UIButton(type: .custom)
    let check = UIButton(type: .system)
    let more = UIButton(type: .system)
    let queue = UIButton(type: .system)
    let space = UIButton(type: .system)
    let expand = UIButton(type: .system)
    private let actions = UIStackView()
    private let avatar = UIImageView()
    private let initial = UILabel()
    private let avatarButton = UIButton(type: .custom)
    private let stackBack = UIView()
    private let episodeIcon = UIImageView()
    private var avatarRequest: UIKitCoverPipeline.CoverRequest?
    private let cover = UIKitCoverBoxView()
    private let duration = UIKitDurationBadge()
    private let seriesBadge = UIButton(type: .custom)
    private let progress = UIKitWatchProgressBar()
    private let episodeProgress = UIProgressView(progressViewStyle: .default)
    private let progressRow = UIStackView()
    private let heading = UIStackView()
    private let disclosure = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()
    let metadata = UILabel()
    private let missing = UILabel()
    private let badge = UIKitMediaBadgeView(horizontalPadding: 6, verticalPadding: 2)
    private let details = UIStackView()
    private let footer = UIStackView()
    private let footerLine = UIStackView()
    private var row: DownloadsCompletedRow?
    private var presentation: CoverPresentation?
    private var accent: UIColor = .systemBlue
    var onAction: ((DownloadsCompletedRow, DownloadsRowAction) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        stackBack.backgroundColor = .tertiarySystemFill
        stackBack.layer.cornerRadius = AppRadius.thumbnail
        stackBack.layer.cornerCurve = .continuous
        episodeIcon.contentMode = .scaleAspectFit
        episodeIcon.isAccessibilityElement = false
        addSubview(stackBack)
        addSubview(episodeIcon)
        cover.configureStyle(cornerRadius: AppRadius.thumbnail, scrim: .none, showsBorder: false)
        cover.addSubview(progress)
        cover.addSubview(duration)
        cover.addSubview(seriesBadge)
        seriesBadge.isUserInteractionEnabled = false
        seriesBadge.translatesAutoresizingMaskIntoConstraints = false
        duration.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            seriesBadge.leadingAnchor.constraint(equalTo: cover.leadingAnchor, constant: 5),
            seriesBadge.topAnchor.constraint(equalTo: cover.topAnchor, constant: 5),
            duration.trailingAnchor.constraint(equalTo: cover.trailingAnchor, constant: -5),
            duration.bottomAnchor.constraint(equalTo: cover.bottomAnchor, constant: -5),
        ])
        avatar.layer.cornerRadius = 21
        avatar.clipsToBounds = true
        initial.font = .systemFont(ofSize: 19, weight: .semibold)
        initial.textAlignment = .center
        title.numberOfLines = 2
        heading.isLayoutMarginsRelativeArrangement = true
        heading.insetsLayoutMarginsFromSafeArea = false
        heading.addArrangedSubview(title)
        subtitle.textColor = .secondaryLabel
        metadata.textColor = .secondaryLabel
        missing.textColor = .systemRed
        missing.numberOfLines = 0
        details.axis = .vertical
        details.spacing = AppSpacing.xs
        footer.spacing = 6
        footer.addArrangedSubview(metadata)
        footerLine.addArrangedSubview(footer)
        footerLine.addArrangedSubview(missing)
        footerLine.addArrangedSubview(disclosure)
        disclosure.tintColor = .tertiaryLabel
        disclosure.preferredSymbolConfiguration = .init(textStyle: .caption2)
        disclosure.setContentHuggingPriority(.required, for: .horizontal)
        missing.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        progressRow.addArrangedSubview(episodeProgress)
        progressRow.addArrangedSubview(UIView())
        let preferredWidth = episodeProgress.widthAnchor.constraint(equalToConstant: 140)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
        for label in [title, subtitle, metadata, missing] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        for view in [heading, subtitle, footerLine, progressRow] { details.addArrangedSubview(view) }
        actions.spacing = AppSpacing.s
        actions.distribution = .equalSpacing
        for button in [queue, space, expand] {
            actions.addArrangedSubview(button)
            let minimumHeight = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimumHeight.priority = .init(999)
            minimumHeight.isActive = true
        }
        for view in [cover, avatar, initial, details, primary, check, avatarButton, more, actions] { addSubview(view) }
        for view in [cover, avatar, initial, details] { view.accessibilityElementsHidden = true }
        more.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        more.tintColor = .secondaryLabel
        more.showsMenuAsPrimaryAction = true
        more.accessibilityLabel = String(localized: "Download actions")
        avatarButton.accessibilityLabel = String(localized: "View Personal Space")
        primary.addAction(UIAction { [weak self] _ in
            guard let self, let row else { return }
            switch row.kind {
            case .video: send(row.selection == nil ? .open : .select)
            case .group: send(.expand)
            case .archive: send(.archive)
            }
        }, for: .touchUpInside)
        check.addAction(UIAction { [weak self] _ in self?.send(.select) }, for: .touchUpInside)
        avatarButton.addAction(UIAction { [weak self] _ in self?.send(.space) }, for: .touchUpInside)
        queue.addAction(UIAction { [weak self] _ in self?.send(.queue) }, for: .touchUpInside)
        space.addAction(UIAction { [weak self] _ in self?.send(.space) }, for: .touchUpInside)
        expand.addAction(UIAction { [weak self] _ in self?.send(.expand) }, for: .touchUpInside)
        addInteraction(UIContextMenuInteraction(delegate: self))
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self,
                                 UITraitHorizontalSizeClass.self]) { (view: DownloadsCompletedCard, _) in
            if let row = view.row { view.updateStyle(row) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ row: DownloadsCompletedRow, presentation: CoverPresentation, accent: UIColor) {
        guard self.row != row || self.presentation != presentation || self.accent != accent else { return }
        self.row = row
        self.presentation = presentation
        self.accent = accent
        let archive = row.kind == .archive
        let hasSpace = row.selection == nil && (row.mid ?? 0) > 0
        title.text = row.title
        title.textColor = row.missing > 0 && row.isChild ? .secondaryLabel : .label
        let compact = row.isGroup && row.cover == nil || archive
        subtitle.text = compact ? [row.subtitle, DownloadsView.byteString(row.bytes)].compactMap { $0 }.joined(separator: "  ") : row.subtitle
        subtitle.isHidden = row.subtitle == nil
        footer.isHidden = compact
        stackBack.isHidden = !row.isGroup || row.cover == nil
        episodeIcon.isHidden = !row.isChild || row.cover != nil || row.selection != nil
        episodeIcon.image = UIImage(systemName: row.missing > 0 ? "exclamationmark.triangle.fill" : "play.circle.fill")
        episodeIcon.tintColor = row.missing > 0 ? .systemRed : accent
        let time = row.cover == nil && row.duration > 0 ? FormatUtils.duration(row.duration) : nil
        metadata.text = [time, DownloadsView.byteString(row.bytes)].compactMap { $0 }.joined(separator: "  ")
        let warning = row.missing == 0 ? nil : String(localized: "Missing files") + (row.isGroup ? ": \(row.missing)" : "")
        missing.isHidden = row.missing == 0
        disclosure.isHidden = !row.isGroup || row.cover == nil || row.selection == nil
        disclosure.image = UIImage(systemName: row.expanded ? "chevron.up" : "chevron.down")
        footerLine.isHidden = compact && missing.isHidden
        cover.isHidden = row.cover == nil
        if cover.isHidden { cover.resetCover() }
        progress.configure(progress: row.progress)
        progressRow.isHidden = row.cover != nil || row.progress == nil
        episodeProgress.progressTintColor = accent
        episodeProgress.progress = Float(row.progress ?? 0)
        let avatarVisible = archive || (row.isGroup && row.cover == nil)
        avatar.isHidden = !avatarVisible
        avatar.backgroundColor = accent.withAlphaComponent(0.13)
        avatar.tintColor = accent
        initial.text = row.title.first.map { String($0).uppercased() } ?? "U"
        initial.textColor = accent
        initial.isHidden = !avatarVisible || archive || row.avatar != nil
        avatarButton.isHidden = !hasSpace
        avatarButton.isAccessibilityElement = false // The same action has a labeled button below.
        UIKitCoverPipeline.cancel(on: avatar, activeRequest: &avatarRequest)
        avatar.image = archive ? UIImage(systemName: "tv.and.mediabox") : nil
        avatar.contentMode = archive ? .center : .scaleAspectFill
        check.isHidden = row.selection == nil
        check.setImage(UIImage(systemName: row.selection == true ? "checkmark.circle.fill" : "circle",
                               withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)), for: .normal)
        check.tintColor = row.selection == true ? accent : .tertiaryLabel
        check.isAccessibilityElement = row.isGroup
        check.accessibilityLabel = row.selection == true ? String(localized: "Deselect All") : String(localized: "Select All")
        check.accessibilityValue = row.title
        primary.accessibilityTraits = row.selection == true ? [.button, .selected] : .button
        let toggle = row.expanded ? String(localized: "Collapse") : String(localized: "Expand")
        primary.accessibilityLabel = [row.title, row.subtitle, row.quality, metadata.text, warning,
                                      row.cover != nil && row.duration > 0 ? FormatUtils.duration(row.duration) : nil,
                                      row.isGroup ? toggle : nil].compactMap { $0 }.joined(separator: ", ")
        switch row.kind {
        case .video(let file, _): primary.accessibilityIdentifier = "downloads.video.\(file.id)"
        case .group(.series(let id), _): primary.accessibilityIdentifier = "downloads.series.\(id)"
        case .group(.uploader(let id), _): primary.accessibilityIdentifier = "downloads.uploader.\(id)"
        case .archive: primary.accessibilityIdentifier = "downloads.bangumiArchiveEntry"
        }
        actions.isHidden = !archive && (!row.isGroup || (row.cover != nil && !row.canPlayQueue))
        queue.isHidden = !row.canPlayQueue
        space.isHidden = !hasSpace
        more.menu = row.selection == nil && !archive ? menu(for: row) : nil
        more.isHidden = more.menu == nil
        updateStyle(row)
    }

    private func button(_ base: UIButton.Configuration, _ title: String, _ symbol: String, _ color: UIColor) -> UIButton.Configuration {
        var config = base
        config.buttonSize = .small
        config.cornerStyle = .capsule
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(scale: .small))
        config.imagePadding = AppSpacing.xs
        if symbol.hasPrefix("chevron") { config.imagePlacement = .trailing }
        let font = UIKitFeedFont.systemFont(textStyle: .caption, weight: symbol == "play.fill" ? .semibold : .medium,
                                            traitCollection: traitCollection)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var result = incoming
            result.font = font
            return result
        }
        config.title = title
        config.baseBackgroundColor = color
        if symbol != "play.fill" { config.baseForegroundColor = color }
        return config
    }

    private func updateStyle(_ row: DownloadsCompletedRow) {
        applyDownloadsCardStyle()
        if row.selection == true { backgroundColor = accent.withAlphaComponent(0.12) }
        if !actions.isHidden {
            let archive = row.kind == .archive
            let toggle = row.expanded ? String(localized: "Collapse") : String(localized: "Expand")
            queue.configuration = button(.filled(), String(localized: "Play Queue"), "play.fill", accent)
            space.configuration = button(.plain(), String(localized: "View Personal Space"), "person.crop.circle", .secondaryLabel)
            expand.configuration = button(.plain(), archive ? String(localized: "View in Series") : toggle,
                                          archive ? "chevron.forward" : row.expanded ? "chevron.up" : "chevron.down",
                                          archive ? accent : .secondaryLabel)
        }
        let child = row.isChild
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        details.spacing = child ? AppSpacing.xs : AppSpacing.tight
        title.numberOfLines = accessible ? 0 : 2
        metadata.numberOfLines = 0
        subtitle.numberOfLines = accessible ? 0 : 2
        title.font = UIKitFeedFont.font(for: child ? .libraryRowMeta : .libraryRowTitle,
                                        weight: child ? .medium : .semibold, traitCollection: traitCollection)
        subtitle.font = UIKitFeedFont.font(for: .libraryRowMeta, monospacedDigit: row.cover == nil, traitCollection: traitCollection)
        metadata.font = UIKitFeedFont.font(for: child ? .libraryRowFooter : .libraryRowMeta,
                                           monospacedDigit: true, traitCollection: traitCollection)
        missing.font = metadata.font
        if row.missing > 0 {
            let icon = UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration: UIImage.SymbolConfiguration(font: metadata.font))
            let text = NSMutableAttributedString()
            if episodeIcon.isHidden, let icon {
                text.append(NSAttributedString(attachment: NSTextAttachment(image: icon.withTintColor(.systemRed, renderingMode: .alwaysOriginal))))
                text.append(NSAttributedString(string: " "))
            }
            let label = String(localized: "Missing files") + (row.isGroup ? " (\(row.missing))" : "")
            text.append(NSAttributedString(string: label))
            missing.attributedText = text
        } else { missing.attributedText = nil }
        if let quality = row.quality, !quality.isEmpty {
            if badge.superview == nil { footer.insertArrangedSubview(badge, at: 0) }
            badge.configurePill(text: quality, backgroundColor: .tertiarySystemFill,
                                textColor: .label, traitCollection: traitCollection)
        } else {
            badge.removeFromSuperview()
        }
        let font = UIKitFeedFont.font(for: .overlayBadge, weight: .medium, monospacedDigit: true, traitCollection: traitCollection)
        duration.configure(duration: row.duration, font: font)
        seriesBadge.isHidden = true
        if case .group(.series, let files) = row.kind {
            var config = UIButton.Configuration.filled()
            config.image = UIImage(systemName: row.isBangumiSeason ? "play.square.stack.fill" : "rectangle.stack.fill",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))
            config.imagePadding = 3
            config.attributedTitle = AttributedString(String(files.count), attributes: AttributeContainer([.font: font]))
            config.baseForegroundColor = .white
            config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.74)
            config.contentInsets = .init(top: 2, leading: 5, bottom: 2, trailing: 5)
            config.cornerStyle = .fixed
            config.background.cornerRadius = AppRadius.badge
            seriesBadge.configuration = config
            seriesBadge.isHidden = false
        }
        setNeedsLayout()
    }

    private func menu(for row: DownloadsCompletedRow) -> UIMenu {
        func item(_ action: DownloadsRowAction, _ title: String, _ symbol: String,
                  _ attributes: UIMenuElement.Attributes = []) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: attributes) { [weak self] _ in
                guard self?.row == row else { return }
                self?.send(action)
            }
        }
        if row.isGroup {
            var items: [UIAction] = []
            if row.canPlayQueue { items.append(item(.queue, String(localized: "Play Queue"), "play.fill")) }
            if (row.mid ?? 0) > 0 { items.append(item(.space, String(localized: "View Personal Space"), "person.crop.circle")) }
            items.append(item(.expand, row.expanded ? String(localized: "Collapse") : String(localized: "Expand"),
                              row.expanded ? "chevron.up" : "chevron.down"))
            items.append(item(.deleteGroup, String(localized: "Delete All"), "trash", .destructive))
            return UIMenu(children: items)
        }
        return UIMenu(children: [
            item(.open, String(localized: "Play"), "play.fill"),
            item(.export, String(localized: "Export video"), "square.and.arrow.up", row.canExport ? [] : .disabled),
            item(.redownload, String(localized: "Re-download"), "arrow.clockwise"),
            item(.delete, String(localized: "Delete"), "trash", .destructive),
        ])
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let menu = more.menu else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    private func send(_ action: DownloadsRowAction) {
        guard let row else { return }
        onAction?(row, action == .expand && row.kind == .archive ? .archive : action)
    }

    func detach() {
        row = nil
        more.menu = nil
        onAction = nil
        cover.resetCover()
        UIKitCoverPipeline.cancel(on: avatar, activeRequest: &avatarRequest)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { layout(width: size.width, apply: false) }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = layout(width: bounds.width, apply: true)
    }

    private func layout(width: CGFloat, apply: Bool) -> CGSize {
        guard let row, let presentation, width > 0 else { return .zero }
        let inset = row.isChild ? AppSpacing.s + 2 : AppSpacing.m
        let gap = row.isChild ? AppSpacing.s : RowGeometry.coverToTextSpacing
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rtl ? width - x - w : x, y: y, width: w, height: h)
        }
        let start: CGFloat = check.isHidden ? (episodeIcon.isHidden ? AppSpacing.m : 38) : 44
        let archiveWidth = row.kind == .archive ? expand.intrinsicContentSize.width : 0
        let inlineArchive = archiveWidth > 0 && width > archiveWidth + 220 && !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let overlayMenu = !more.isHidden && row.cover != nil && !row.isChild
        let end: CGFloat = inlineArchive ? AppSpacing.m + archiveWidth : more.isHidden || overlayMenu ? AppSpacing.m : 44
        let available = max(1, width - start - end)
        var image = CGSize.zero
        if !cover.isHidden {
            var w = DownloadsView.coverWidth(columnWidth: width + DownloadsView.gridHorizontalHalfGap * 2,
                                             isRegularWidth: traitCollection.horizontalSizeClass == .regular)
            if row.isChild { w = min(96, w) }
            image = presentation.size(width: w)
        } else if !avatar.isHidden { image = CGSize(width: 42, height: 42) }
        let stackOffset: CGFloat = stackBack.isHidden ? 0 : 4
        let menuWidth = overlayMenu ? DownloadsView.trailingMenuTitleInset : 0
        let vertical = image.width > 0 && (traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || available - image.width - gap - menuWidth < 96)
        let offset = vertical || image.width == 0 ? 0 : image.width + gap
        let top = vertical ? image.height + stackOffset + gap : 0
        let textWidth = max(1, available - offset)
        heading.directionalLayoutMargins = .init(top: 0, leading: 0, bottom: 0,
            trailing: vertical ? 0 : menuWidth)
        let badgeWidth = badge.superview == nil ? 0 : badge.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width + footer.spacing
        let metaWidth = footer.isHidden ? 0 : badgeWidth + metadata.intrinsicContentSize.width
        let wrap = badgeWidth > 0 && metaWidth > textWidth
        footer.axis = wrap ? .vertical : .horizontal
        footer.alignment = wrap ? .leading : .center
        let wrapWarning = !missing.isHidden && (row.isChild || metaWidth + missing.intrinsicContentSize.width + 6 > textWidth)
        footerLine.axis = wrapWarning ? .vertical : .horizontal
        footerLine.alignment = wrapWarning ? .leading : .center
        footerLine.spacing = wrapWarning ? 3 : 6
        let textHeight = ceil(details.systemLayoutSizeFitting(
            CGSize(width: textWidth, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        let body = max(44, max(image.height + stackOffset, top + textHeight))
        var height = body + inset * 2
        if inlineArchive {
            actions.axis = .horizontal
            if apply { actions.frame = frame(width - end, inset, archiveWidth, body) }
        } else if !actions.isHidden {
            let actionWidth = max(1, width - 2 * inset)
            let buttons = actions.arrangedSubviews.filter { !$0.isHidden }
            let needed = buttons.reduce(-actions.spacing) { $0 + $1.intrinsicContentSize.width + actions.spacing }
            actions.axis = needed > actionWidth ? .vertical : .horizontal
            let h = ceil(actions.systemLayoutSizeFitting(CGSize(width: actionWidth, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
            if apply { actions.frame = frame(inset, height - inset + AppSpacing.s, actionWidth, h) }
            height += AppSpacing.s + h
        }
        if apply {
            let imageFrame = frame(start, inset + stackOffset, image.width, image.height)
            stackBack.frame = frame(start + 6, inset, max(0, image.width - 12), image.height)
            episodeIcon.frame = frame(AppSpacing.m, inset, 18, 22)
            check.frame = frame(0, inset, 44, body)
            more.frame = frame(width - 44, overlayMenu ? 0 : inset + body / 2 - 22, 44, 44)
            primary.frame = frame(0, 0, width, body + 2 * inset)
            let centered = !avatar.isHidden && !vertical ? (body - textHeight) / 2 : 0
            details.frame = frame(start + offset, inset + top + centered, textWidth, textHeight)
            if let url = row.cover {
                cover.frame = imageFrame
                progress.frame = CGRect(x: 0, y: image.height - 3, width: image.width, height: 3)
                cover.setCover(request: UIKitCoverPipeline.request(sources: VideoCoverSources(widescreen: url),
                    drawnBox: image, presentation: presentation, scale: traitCollection.displayScale))
            } else if !avatar.isHidden {
                avatar.frame = imageFrame
                avatarButton.frame = imageFrame
                initial.frame = imageFrame
                if let url = row.avatar {
                    UIKitCoverPipeline.apply(to: avatar, request: UIKitCoverPipeline.avatarRequest(
                        urlString: url, pointSize: 42, scale: traitCollection.displayScale
                    ), activeRequest: &avatarRequest, placeholderImage: UIImage(systemName: "person.crop.circle.fill"))
                }
            }
        }
        return CGSize(width: width, height: ceil(height))
    }
}
