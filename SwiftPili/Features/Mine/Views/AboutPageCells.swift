import UIKit

final class AboutPageHeader: UITableViewCell {
    private let icon = UIImageView()
    private let shadow = UIView()

    init(info: AppBuildInfo) {
        super.init(style: .default, reuseIdentifier: nil)
        backgroundConfiguration = .clear()
        selectionStyle = .none
        icon.contentMode = .scaleAspectFit
        icon.layer.cornerRadius = AppRadius.panel
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true
        icon.frame = CGRect(x: 0, y: 0, width: 88, height: 88)
        shadow.addSubview(icon)
        shadow.widthAnchor.constraint(equalToConstant: 88).isActive = true
        shadow.heightAnchor.constraint(equalToConstant: 88).isActive = true
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.shadowOffset = CGSize(width: 0, height: 3)
        shadow.layer.shadowRadius = 8

        let name = UILabel()
        name.text = info.displayName
        name.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 22, weight: .semibold))
        let version = UILabel()
        let summary = SettingsSummaryFormatter.join([info.version, info.gitCommit])
        version.text = summary
        version.isHidden = summary.isEmpty
        version.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 15, weight: .regular))
        version.textColor = .secondaryLabel
        let descriptionLabel = UILabel()
        descriptionLabel.text = String(localized: "Native iOS / iPadOS Bilibili client built with Swift 6.")
        descriptionLabel.font = .preferredFont(forTextStyle: .footnote)
        descriptionLabel.textColor = .secondaryLabel
        for label in [name, version, descriptionLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textAlignment = .center
        }
        let stack = UIStackView(arrangedSubviews: [shadow, name, version, descriptionLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = AppSpacing.s
        stack.setCustomSpacing(10, after: summary.isEmpty ? name : version)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: margins.topAnchor, constant: AppSpacing.s),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -AppSpacing.s),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor)
        ])
        isAccessibilityElement = true
        accessibilityLabel = [name.text, version.text, descriptionLabel.text].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.refreshIcon()
        }
        refreshIcon()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func refreshIcon() {
        let dark = traitCollection.userInterfaceStyle == .dark
        shadow.layer.shadowOpacity = dark ? 0.32 : 0.10
        icon.image = AppBuildInfo.safeAppIconImage(activeAlternateIconName: UIApplication.shared.alternateIconName,
                                                  isDark: dark, side: 88 * max(traitCollection.displayScale, 2))
    }
}

@MainActor
enum AboutPageCells {
    private static func arrow(_ symbol: String = "arrow.up.right") -> UIImageView {
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1))
        let view = UIImageView(image: image)
        view.tintColor = .tertiaryLabel
        view.isAccessibilityElement = false
        return view
    }

    private static func badge(_ title: String, color: UIColor, weight: UIFont.Weight = .semibold) -> UILabel {
        let label = UILabel()
        label.text = title
        label.textColor = color
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: weight))
        label.adjustsFontForContentSizeCategory = true
        label.sizeToFit()
        return label
    }

    static func button(_ title: String, subtitle: String? = nil, symbol: String? = nil,
                       tint: UIColor = .secondaryLabel) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.textProperties.numberOfLines = 0
        content.image = symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = tint
        content.imageToTextPadding = AppSpacing.m
        content.secondaryText = subtitle
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.textToSecondaryTextVerticalPadding = 2
        cell.contentConfiguration = content
        cell.isAccessibilityElement = true
        cell.accessibilityTraits = .button
        cell.accessibilityLabel = [title, subtitle].compactMap { $0 }.joined(separator: ", ")
        return cell
    }

    static func link(_ title: String, subtitle: String? = nil, symbol: String? = nil,
                     tint: UIColor = .secondaryLabel) -> UITableViewCell {
        let cell = button(title, subtitle: subtitle, symbol: symbol, tint: tint)
        cell.accessibilityTraits = .link
        cell.accessoryView = arrow()
        return cell
    }

    static func license() -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.valueCell()
        content.text = String(localized: "Open Source License")
        content.textProperties.numberOfLines = 0
        content.image = UIImage(systemName: "doc.text")
        content.imageProperties.tintColor = .systemIndigo
        content.secondaryText = "GPL-3.0"
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        cell.contentConfiguration = content
        cell.accessibilityTraits = .link
        return cell
    }

    static func check(_ state: AboutUpdateViewModel.State) -> UITableViewCell {
        let cell = button(String(localized: "Check for GitHub Release Updates"),
                          symbol: "arrow.triangle.2.circlepath.circle", tint: .systemGreen)
        switch state {
        case .idle: break
        case .checking:
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
            cell.isUserInteractionEnabled = false
            cell.accessibilityTraits.insert(.notEnabled)
            cell.accessibilityValue = String(localized: "Checking Releases…")
        case .resolved(.upToDate):
            cell.accessibilityValue = String(localized: "Up to Date")
            cell.accessoryView = badge(String(localized: "Up to Date"), color: .secondaryLabel, weight: .medium)
        case .resolved(.updateAvailable):
            cell.accessibilityValue = String(localized: "Update Available")
            cell.accessoryView = badge(String(localized: "Update Available"), color: .biliAccent)
        case .failed:
            let icon = UIImageView(image: UIImage(systemName: "exclamationmark.circle"))
            icon.tintColor = .secondaryLabel
            cell.accessoryView = icon
        }
        return cell
    }

    static func notice(_ title: String, link: Bool) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.cell()
        content.text = title
        content.textProperties.font = .preferredFont(forTextStyle: .footnote)
        content.textProperties.color = .secondaryLabel
        content.textProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.accessibilityTraits = link ? .link : .staticText
        if link { cell.accessoryView = arrow() } else { cell.selectionStyle = .none }
        return cell
    }

    static func release(_ item: RemoteAppRelease, newer: Bool, width: CGFloat) -> UITableViewCell {
        let date = item.publishedAt?.formatted(.dateTime.year().month().day().hour().minute())
        let cell = link(String(localized: "Latest Release: \(item.displayTitle)"), subtitle: date)
        if var content = cell.contentConfiguration as? UIListContentConfiguration {
            content.textProperties.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
                for: .systemFont(ofSize: 15, weight: newer ? .semibold : .regular))
            content.textProperties.color = newer ? .biliAccent : .label
            content.textToSecondaryTextVerticalPadding = 3
            if newer {
                let download = String(localized: "Open Release Download")
                cell.accessibilityValue = download
                let label = badge(download, color: .biliAccent)
                if label.bounds.width < width * 0.35, !cell.traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                    let accessory = UIStackView(arrangedSubviews: [label, arrow()])
                    accessory.spacing = AppSpacing.m
                    accessory.alignment = .center
                    accessory.frame.size = accessory.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
                    cell.accessoryView = accessory
                } else {
                    let text = NSMutableAttributedString(string: date.map { $0 + "\n" } ?? "")
                    text.append(NSAttributedString(string: download, attributes: [
                        .foregroundColor: UIColor.biliAccent, .font: label.font as Any
                    ]))
                    content.secondaryAttributedText = text
                }
            }
            cell.contentConfiguration = content
        }
        return cell
    }

    static func copySource(copied: Bool) -> UITableViewCell {
        let cell = button(String(localized: "Copy Sideload Source URL"), subtitle: "altsource.json",
                          symbol: "doc.on.doc", tint: .systemTeal)
        if var content = cell.contentConfiguration as? UIListContentConfiguration {
            content.secondaryTextProperties.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
                for: .monospacedSystemFont(ofSize: 12, weight: .regular))
            cell.contentConfiguration = content
        }
        if copied {
            cell.accessibilityValue = String(localized: "Copied")
            cell.accessoryView = badge(String(localized: "Copied"), color: .systemGreen)
        }
        return cell
    }

    static func installer(_ target: SideloadInstallerTarget) -> UITableViewCell {
        let title: String = switch target {
        case .sideStore: String(localized: "Add to SideStore")
        case .altStore: String(localized: "Add to AltStore")
        case .feather: String(localized: "Add to Feather")
        }
        let cell = button(title, symbol: target.symbol, tint: .systemPurple)
        cell.accessoryView = arrow("arrow.up.forward.app")
        return cell
    }

    static func value(_ title: String, _ value: String?, monospaced: Bool = false, modified: Bool = false) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        cell.isAccessibilityElement = false
        let name = UILabel()
        name.font = .preferredFont(forTextStyle: .body)
        name.adjustsFontForContentSizeCategory = true
        name.text = title
        name.numberOfLines = 0
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        let text = UITextView()
        text.isEditable = false
        text.isSelectable = value != nil
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.font = monospaced && value != nil
            ? UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
            : .preferredFont(forTextStyle: .body)
        text.adjustsFontForContentSizeCategory = true
        text.textColor = .secondaryLabel
        text.textAlignment = cell.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .left : .right
        text.text = value ?? String(localized: "Unknown")
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [UIView] = [name, text]
        if modified, value != nil {
            let dirty = UILabel()
            dirty.text = String(localized: "Modified")
            dirty.font = .preferredFont(forTextStyle: .body)
            dirty.adjustsFontForContentSizeCategory = true
            dirty.textColor = .secondaryLabel
            dirty.numberOfLines = 0
            views.append(dirty)
        }
        cell.installCDNStack(views)
        return cell
    }
}
