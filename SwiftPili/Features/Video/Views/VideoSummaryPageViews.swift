import UIKit

@MainActor
class VideoSummaryControl: UIControl {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }

    override func accessibilityActivate() -> Bool {
        guard isEnabled, let onTap else { return false }
        onTap()
        return true
    }

    func install(_ content: UIView, horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontal),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontal),
            content.topAnchor.constraint(equalTo: topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -vertical),
        ])
    }
}

@MainActor
final class VideoSummaryCapsule: VideoSummaryControl {
    private let title = UILabel()
    private let count = UILabel()
    private let sparkle = UIImageView(image: UIImage(systemName: "sparkles"))
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityLabel = String(localized: "AI Summary")
        accessibilityIdentifier = "video.detail.aiSummaryCapsule"
        title.text = accessibilityLabel
        title.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: .semibold, traitCollection: traitCollection)
        title.adjustsFontForContentSizeCategory = true
        count.font = UIKitFeedFont.systemFont(textStyle: .caption2, weight: .medium, traitCollection: traitCollection)
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel
        count.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sparkle.preferredSymbolConfiguration = .init(font: title.font)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.preferredSymbolConfiguration = .init(pointSize: 10, weight: .semibold)
        chevron.tintColor = .tertiaryLabel
        stack.alignment = .center
        stack.spacing = 6
        for item in [sparkle, title, count, chevron] { stack.addArrangedSubview(item) }
        install(stack, horizontal: 11)
        layer.cornerRadius = 15
        layer.borderWidth = 0.75
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (entry: VideoSummaryCapsule, _) in
            entry.sparkle.preferredSymbolConfiguration = .init(font: entry.title.font)
            entry.invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: CGSize {
        let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: ceil(size.width) + 22, height: 30)
    }

    func configure(sectionCount: Int, accent: UIColor, onOpen: @escaping () -> Void) {
        count.text = sectionCount > 0 ? String(localized: "\(sectionCount) sections") : nil
        count.isHidden = sectionCount == 0
        accessibilityValue = count.text
        sparkle.tintColor = accent
        title.textColor = accent
        backgroundColor = accent.withAlphaComponent(0.10)
        layer.borderColor = accent.withAlphaComponent(0.22).cgColor
        onTap = onOpen
        invalidateIntrinsicContentSize()
    }
}

@MainActor
final class VideoSummaryPartChip: VideoSummaryControl {
    let cid: Int
    private let title = UILabel()

    init(part: VideoSummaryPageController.Part) {
        cid = part.cid
        super.init(frame: .zero)
        title.text = part.title
        title.adjustsFontForContentSizeCategory = true
        accessibilityLabel = part.title
        install(title, horizontal: 11, vertical: 6)
        widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    func update(selected: Bool, accent: UIColor) {
        isSelected = selected
        accessibilityTraits = selected ? [.button, .selected] : .button
        title.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: selected ? .semibold : .medium,
                                              traitCollection: traitCollection)
        title.textColor = selected ? accent : .label
        backgroundColor = selected ? accent.withAlphaComponent(0.14) : .tertiarySystemFill
        layer.borderColor = accent.withAlphaComponent(0.45).cgColor
        layer.borderWidth = selected ? 1 : 0
    }
}

@MainActor
final class VideoSummaryOutlineRow: VideoSummaryControl {
    private let prominent: Bool
    private let timestamp = UILabel()
    private let text = UILabel()
    private let pill = UIView()

    init(seconds: TimeInterval, title: String, prominent: Bool) {
        self.prominent = prominent
        super.init(frame: .zero)
        let safe = seconds.isFinite ? min(max(seconds, 0), Double(Int32.max)) : 0
        let time = FormatUtils.duration(Int(safe))
        timestamp.text = time
        timestamp.adjustsFontForContentSizeCategory = true
        timestamp.setContentCompressionResistancePriority(.required, for: .horizontal)
        timestamp.setContentHuggingPriority(.required, for: .horizontal)
        text.text = title
        text.numberOfLines = 0
        text.adjustsFontForContentSizeCategory = true
        accessibilityLabel = "\(time), \(title)"
        for item in [pill, timestamp, text] {
            item.isUserInteractionEnabled = false
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        let x: CGFloat = prominent ? 7 : 6
        let y: CGFloat = prominent ? 3 : 2
        let top = pill.topAnchor.constraint(equalTo: topAnchor)
        top.priority = .defaultLow
        // The taller of the timestamp and wrapped title determines the scroll content height.
        let fit = heightAnchor.constraint(equalToConstant: 0)
        fit.priority = .fittingSizeLevel
        NSLayoutConstraint.activate([
            fit,
            pill.leadingAnchor.constraint(equalTo: leadingAnchor),
            pill.topAnchor.constraint(greaterThanOrEqualTo: topAnchor), top,
            pill.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            timestamp.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: x),
            timestamp.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -x),
            timestamp.topAnchor.constraint(equalTo: pill.topAnchor, constant: y),
            timestamp.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -y),
            text.leadingAnchor.constraint(equalTo: pill.trailingAnchor, constant: prominent ? 8 : 7),
            text.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            text.firstBaselineAnchor.constraint(equalTo: timestamp.firstBaselineAnchor),
            text.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pill.layer.cornerRadius = pill.bounds.height / 2
    }

    func update(active: Bool, accent: UIColor) {
        isSelected = active
        accessibilityTraits = active ? [.button, .selected] : .button
        timestamp.font = UIKitFeedFont.systemFont(textStyle: .caption2, weight: active || prominent ? .semibold : .medium,
                                                  monospacedDigit: true, traitCollection: traitCollection)
        timestamp.textColor = active ? .white : (prominent ? accent : .secondaryLabel)
        pill.backgroundColor = active ? accent : (prominent ? accent.withAlphaComponent(0.12) : .quaternarySystemFill)
        text.font = UIKitFeedFont.systemFont(textStyle: prominent ? .subheadline : .caption,
                                             weight: prominent || active ? .semibold : .regular,
                                             traitCollection: traitCollection)
        text.textColor = active ? accent : (prominent ? .label : .secondaryLabel)
    }
}
