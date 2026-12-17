import UIKit

class SponsorBlockPanelCell: UITableViewCell {
    let row = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let minimum = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimum.priority = .defaultHigh
        NSLayoutConstraint.activate([
            minimum,
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6)
        ])
    }

    convenience init(_ views: UIView...) {
        self.init(style: .default, reuseIdentifier: nil)
        for view in views { row.addArrangedSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func label(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }
}

final class SponsorBlockPanelMarkCell: SponsorBlockPanelCell {
    let time = UILabel()
    let button = UIButton(type: .system)

    init(title: String) {
        super.init(style: .default, reuseIdentifier: nil)
        time.font = .preferredFont(forTextStyle: .body)
        time.adjustsFontForContentSizeCategory = true
        time.textColor = .secondaryLabel
        time.textAlignment = .right
        time.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setTitle(String(localized: "Set"), for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.accessibilityLabel = [title, String(localized: "Set")].joined(separator: ", ")
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addArrangedSubview(Self.label(title))
        row.addArrangedSubview(time)
        row.addArrangedSubview(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ mark: Double?, enabled: Bool) {
        time.text = mark.map { FormatUtils.duration(Int($0)) } ?? "—"
        button.isEnabled = enabled
        button.accessibilityValue = time.text
    }
}

final class SponsorBlockPanelSegmentCell: SponsorBlockPanelCell {
    private let stripe = UIView()
    private let name = UILabel()
    let time = UILabel()
    let jump = UIButton(type: .system)
    let up = UIButton(type: .system)
    let down = UIButton(type: .system)
    let spinner = UIActivityIndicatorView(style: .medium)
    var onJump: (() -> Void)?
    var onVote: ((Int) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        stripe.layer.cornerRadius = AppRadius.badge
        stripe.widthAnchor.constraint(equalToConstant: 6).isActive = true
        stripe.heightAnchor.constraint(equalToConstant: 30).isActive = true
        name.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        name.numberOfLines = 0
        name.adjustsFontForContentSizeCategory = true
        time.font = .preferredFont(forTextStyle: .caption1)
        time.textColor = .secondaryLabel
        time.numberOfLines = 0
        time.adjustsFontForContentSizeCategory = true
        let labels = UIStackView(arrangedSubviews: [name, time])
        labels.axis = .vertical
        labels.spacing = 2
        row.spacing = 12
        row.addArrangedSubview(stripe)
        row.addArrangedSubview(labels)
        let actions = UIStackView(arrangedSubviews: [jump, up, down, spinner])
        actions.alignment = .center
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addArrangedSubview(actions)
        for (button, symbol, label) in [
            (jump, "arrow.right.to.line", String(localized: "Play")),
            (up, "hand.thumbsup", String(localized: "Like")),
            (down, "hand.thumbsdown", String(localized: "Dislike"))
        ] {
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.accessibilityLabel = label
            let width = button.widthAnchor.constraint(equalToConstant: 34)
            width.priority = UILayoutPriority(999)
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        jump.addAction(UIAction { [weak self] _ in self?.onJump?() }, for: .touchUpInside)
        up.addAction(UIAction { [weak self] _ in self?.onVote?(1) }, for: .touchUpInside)
        down.addAction(UIAction { [weak self] _ in self?.onVote?(0) }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ segment: SponsorSegment, voting: String?) {
        stripe.backgroundColor = segment.category.color
        name.text = segment.category.displayName
        let start = FormatUtils.duration(Int(segment.start))
        time.text = segment.isPOI ? start : "\(start) – \(FormatUtils.duration(Int(segment.end)))"
        jump.accessibilityValue = start
        up.isEnabled = voting == nil
        down.isEnabled = voting == nil
        up.isHidden = voting == segment.uuid
        down.isHidden = voting == segment.uuid
        if voting == segment.uuid { spinner.startAnimating() } else { spinner.stopAnimating() }
    }
}
