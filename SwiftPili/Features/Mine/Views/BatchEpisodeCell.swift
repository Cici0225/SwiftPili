import UIKit

final class BatchEpisodeCell: UITableViewCell {
    private let icon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let index = BatchEpisodeBadge(horizontal: 6, vertical: 2)
    private let name = UILabel()
    private let duration = UILabel()
    private let statusLabel = BatchEpisodeBadge(horizontal: 8, vertical: 3)
    private let heading = UIStackView()
    private let content = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        isAccessibilityElement = true
        selectionStyle = .none
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3)
        icon.contentMode = .scaleAspectFit
        icon.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.transform = CGAffineTransform(scaleX: 0.75, y: 0.75)

        index.layer.cornerRadius = 5
        index.layer.cornerCurve = .continuous
        name.numberOfLines = 2
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heading.addArrangedSubview(index)
        heading.addArrangedSubview(name)
        heading.spacing = 6
        duration.textColor = .secondaryLabel
        let details = UIStackView(arrangedSubviews: [heading, duration])
        details.axis = .vertical
        details.spacing = 3

        content.addArrangedSubview(details)
        content.addArrangedSubview(statusLabel)
        updateFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: BatchEpisodeCell, _) in
            cell.updateFonts()
        }
        let row = UIStackView(arrangedSubviews: [icon, content])
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateFonts() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection).pointSize
        index.font = .systemFont(ofSize: caption, weight: .semibold)
        name.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let small = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection).pointSize
        duration.font = .monospacedDigitSystemFont(ofSize: small, weight: .regular)
        statusLabel.font = .monospacedDigitSystemFont(ofSize: caption, weight: .medium)
        statusLabel.numberOfLines = large ? 0 : 1
        statusLabel.layer.cornerRadius = ceil(statusLabel.font.lineHeight + 6) / 2
        for stack in [heading, content] {
            stack.axis = large ? .vertical : .horizontal
            stack.alignment = large ? .leading : .center
        }
        content.spacing = large ? 6 : 12
    }

    func configure(item: BatchDownloadEpisodeItem, status: BatchDownloadItemStatus, selected: Bool) {
        let accent = UIColor.biliAccent
        index.text = item.indexLabel
        index.textColor = status.isSelectable ? accent : .secondaryLabel
        index.backgroundColor = index.textColor.withAlphaComponent(status.isSelectable ? 0.14 : 0.12)
        name.text = item.title
        name.textColor = status.isSelectable ? .label : .secondaryLabel
        duration.text = item.durationSeconds > 0 ? FormatUtils.duration(item.durationSeconds) : nil
        duration.isHidden = duration.text == nil
        statusLabel.isHidden = status.isSelectable
        accessibilityTraits = status.isSelectable ? [.button] : [.button, .notEnabled]
        switch status {
        case .uncached:
            spinner.stopAnimating()
            icon.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
            icon.tintColor = selected ? accent : .tertiaryLabel
            statusLabel.text = nil
            if selected { accessibilityTraits.insert(.selected) }
        case .cached:
            spinner.stopAnimating()
            icon.image = UIImage(systemName: "checkmark.circle.fill")
            icon.tintColor = .systemGreen
            statusLabel.textColor = .systemGreen
            statusLabel.text = String(localized: "Cached")
        case .downloading(let fraction):
            icon.image = nil
            spinner.startAnimating()
            statusLabel.textColor = accent
            var text = String(localized: "Downloading")
            if let fraction, fraction.isFinite, fraction > 0 {
                text += " \(Int((min(fraction, 1) * 100).rounded()))%"
            }
            statusLabel.text = text
        }
        statusLabel.backgroundColor = statusLabel.textColor.withAlphaComponent(0.12)
        accessibilityLabel = [index.text, name.text, duration.text].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = status.isSelectable ? "" : statusLabel.text
    }
}

private final class BatchEpisodeBadge: UILabel {
    private let padding: UIEdgeInsets

    init(horizontal: CGFloat, vertical: CGFloat) {
        padding = .init(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        super.init(frame: .zero)
        clipsToBounds = true
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: padding))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if numberOfLines == 0 {
            let width = max(0, bounds.width - padding.left - padding.right)
            if preferredMaxLayoutWidth != width { preferredMaxLayoutWidth = width }
        }
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + padding.left + padding.right, height: size.height + padding.top + padding.bottom)
    }
}
