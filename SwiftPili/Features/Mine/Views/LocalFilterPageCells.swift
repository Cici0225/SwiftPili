import UIKit

@MainActor
final class LocalFilterPageCell: UITableViewCell {
    private let avatar = UIImageView()
    private var request: UIKitCoverPipeline.CoverRequest?
    private let name = UILabel()
    private let badge = UIButton(type: .custom)
    private let detail = UILabel()
    private let identifier = UILabel()
    private let info = UIStackView()
    private let heading = UIStackView()
    private let lines = UIStackView()
    private let row = UIStackView()
    let action = UIButton(type: .system)
    private var handler: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .secondarySystemGroupedBackground
        avatar.layer.cornerRadius = 20
        avatar.clipsToBounds = true
        avatar.tintColor = .tertiaryLabel
        avatar.backgroundColor = .secondarySystemFill
        avatar.isHidden = true
        badge.isUserInteractionEnabled = false
        badge.accessibilityTraits = .staticText
        badge.isHidden = true
        heading.spacing = 6
        heading.alignment = .center
        heading.addArrangedSubview(name)
        heading.addArrangedSubview(badge)
        info.spacing = 8
        info.alignment = .firstBaseline
        info.addArrangedSubview(detail)
        info.addArrangedSubview(identifier)
        info.isHidden = true
        lines.axis = .vertical
        lines.alignment = .leading
        lines.addArrangedSubview(heading)
        lines.addArrangedSubview(info)
        for label in [name, detail, identifier] {
            label.adjustsFontForContentSizeCategory = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        identifier.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        identifier.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize,
                                                      weight: .regular)
        identifier.textColor = .secondaryLabel
        action.addTarget(self, action: #selector(activate), for: .touchUpInside)
        for button in [action, badge] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        }
        row.spacing = AppSpacing.m
        row.alignment = .center
        [avatar, lines, action].forEach { row.addArrangedSubview($0) }
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let width = avatar.widthAnchor.constraint(equalToConstant: 40)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width, avatar.heightAnchor.constraint(equalTo: avatar.widthAnchor),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.adjustLayout()
        }
        adjustLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func adjustLayout() {
        let expanded = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.axis = expanded ? .vertical : .horizontal
        row.alignment = expanded ? .leading : .center
        heading.axis = expanded ? .vertical : .horizontal
        heading.alignment = expanded ? .leading : .center
        info.axis = expanded ? .vertical : .horizontal
        info.alignment = expanded ? .leading : .firstBaseline
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        UIKitCoverPipeline.cancel(on: avatar, activeRequest: &request)
        handler = nil
        accessoryView = nil
        avatar.isHidden = true
        badge.isHidden = true
        action.isHidden = true
        action.isUserInteractionEnabled = true
        action.accessibilityTraits = .button
        info.isHidden = true
        selectionStyle = .default
    }

    @objc private func activate() { handler?() }

    private func setText(_ text: String, regex: Bool = false, secondary: Bool = false) {
        let body = UIFont.preferredFont(forTextStyle: .body)
        name.font = regex ? .monospacedSystemFont(ofSize: body.pointSize, weight: .regular) : body
        name.textColor = secondary ? .secondaryLabel : .label
        name.text = text
        name.numberOfLines = 2
        lines.spacing = 4
    }

    private func setDetail(_ text: String?, id: String? = nil, error: Bool = false) {
        detail.text = text
        detail.isHidden = text?.isEmpty != false
        detail.numberOfLines = id == nil ? 2 : 1
        detail.font = .preferredFont(forTextStyle: error ? .caption2 : .caption1)
        detail.textColor = error ? .systemRed : .secondaryLabel
        identifier.text = id
        identifier.isHidden = id == nil
        info.isHidden = detail.isHidden && identifier.isHidden
        if error, let text {
            let attachment = NSTextAttachment()
            attachment.image = UIImage(systemName: "exclamationmark.triangle.fill", withConfiguration:
                UIImage.SymbolConfiguration(textStyle: .caption2))?.withTintColor(.systemRed)
            let warning = NSMutableAttributedString(attachment: attachment)
            warning.append(NSAttributedString(string: " " + text))
            detail.attributedText = warning
        }
    }

    private func setAction(_ text: String, importing: Bool = false, perform: @escaping () -> Void) {
        handler = perform
        action.isHidden = false
        var config = UIButton.Configuration.filled()
        config.baseForegroundColor = importing ? .biliAccent : .label
        config.baseBackgroundColor = importing ? .biliAccent.withAlphaComponent(0.14) : .tertiarySystemFill
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 6, leading: AppSpacing.m, bottom: 6, trailing: AppSpacing.m)
        let font = UIKitFeedFont.font(for: .controlLabel, weight: importing ? .semibold : .medium,
                                      traitCollection: traitCollection)
        config.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: font]))
        action.configuration = config
    }

    func configure(_ entry: BlockedUPEntry, remove: @escaping () -> Void) {
        avatar.isHidden = false
        UIKitCoverPipeline.apply(to: avatar,
            request: UIKitCoverPipeline.avatarRequest(urlString: entry.face, pointSize: 40, scale: traitCollection.displayScale),
            activeRequest: &request, placeholderImage: UIImage(systemName: "person.crop.circle.fill"))
        setText(entry.name)
        name.numberOfLines = 1
        lines.spacing = 2
        setDetail(nil, id: "UID \(entry.mid)")
        setAction(String(localized: "Remove"), perform: remove)
    }

    func configure(_ entry: BlockedVideoEntry, remove: @escaping () -> Void) {
        let id = entry.bvid.flatMap { $0.isEmpty ? nil : $0 } ?? entry.aid.map { "av\($0)" }
        setText(entry.title.isEmpty ? (id ?? entry.id) : entry.title)
        lines.spacing = 3
        setDetail(entry.ownerName, id: id)
        setAction(String(localized: "Remove"), perform: remove)
    }

    private func setBadge(_ text: String, color: UIColor, first: Bool) {
        heading.removeArrangedSubview(badge)
        heading.insertArrangedSubview(badge, at: first ? 0 : 1)
        badge.isHidden = false
        var config = UIButton.Configuration.filled()
        config.baseForegroundColor = color
        config.baseBackgroundColor = color.withAlphaComponent(0.12)
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 2, leading: 6, bottom: 2, trailing: 6)
        let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .semibold)
        config.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: font]))
        badge.configuration = config
    }

    func configure(_ rule: KeywordFilterRule, control: UISwitch) {
        selectionStyle = .none
        action.isHidden = true
        accessoryView = control
        setText(rule.pattern, regex: rule.isRegex, secondary: !rule.isEnabled)
        if rule.isRegex {
            setBadge(String(localized: "Regex"), color: .biliAccent, first: false)
            setDetail(LocalContentFilterStore.validateRegex(rule.pattern), error: true)
        }
    }

    func configure(_ rule: CloudDanmakuFilterRule, imported: Bool, perform: @escaping () -> Void) {
        selectionStyle = .none
        setText(rule.filter, regex: rule.isRegex)
        setDetail(rule.comment?.trimmingCharacters(in: .whitespacesAndNewlines))
        switch rule.kind {
        case .keyword: setBadge(String(localized: "Keyword"), color: .systemBlue, first: true)
        case .regex: setBadge(String(localized: "Regex"), color: .systemPurple, first: true)
        case .userHash: setBadge(String(localized: "User Hash"), color: .systemOrange, first: true)
        case nil: setBadge(String(localized: "Other"), color: .secondaryLabel, first: true)
        }
        if rule.isImportableAsKeywordRule && !imported {
            setAction(String(localized: "Import"), importing: true, perform: perform)
        } else {
            action.isHidden = false
            action.isUserInteractionEnabled = false
            action.accessibilityTraits = .staticText
            var config = UIButton.Configuration.plain()
            config.contentInsets = .zero
            config.baseForegroundColor = imported ? .secondaryLabel : .tertiaryLabel
            let text = imported ? String(localized: "Imported") : String(localized: "Danmaku Only")
            let font = UIFont.preferredFont(forTextStyle: imported ? .caption1 : .caption2)
            config.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: font]))
            if imported {
                config.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(font: font))
                config.imagePadding = 4
            }
            action.configuration = config
        }
    }
}
