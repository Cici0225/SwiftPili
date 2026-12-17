import UIKit

final class DanmakuGlobalSenderGrid: UIStackView {
    private let hashes: [String]
    private let remove: (String) -> Void
    private var columns = 0

    init(_ hashes: [String], width: CGFloat, remove: @escaping (String) -> Void) {
        self.hashes = hashes
        self.remove = remove
        super.init(frame: .zero)
        axis = .vertical
        spacing = 8
        arrange(width: width)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        if bounds.width > 0 { arrange(width: bounds.width) }
        super.layoutSubviews()
    }

    private func arrange(width: CGFloat) {
        let count = max(1, Int((width + 8) / 126))
        guard columns != count else { return }
        columns = count
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: hashes.count, by: count) {
            let row = UIStackView()
            row.spacing = 8
            row.distribution = .fillEqually
            for index in start..<(start + count) {
                guard hashes.indices.contains(index) else { row.addArrangedSubview(UIView()); continue }
                let hash = hashes[index]
                let name = UILabel()
                name.text = hash
                name.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedSystemFont(ofSize: 12, weight: .regular))
                name.adjustsFontForContentSizeCategory = true
                name.lineBreakMode = .byTruncatingMiddle
                let button = UIButton(type: .system, primaryAction: UIAction { [remove] _ in remove(hash) })
                button.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1)), for: .normal)
                button.tintColor = .secondaryLabel
                button.accessibilityLabel = String(localized: "Unblock sender")
                button.accessibilityValue = hash
                button.setContentCompressionResistancePriority(.required, for: .horizontal)
                let chip = DanmakuGlobalCell.stack([name, button], spacing: 6)
                chip.isLayoutMarginsRelativeArrangement = true
                chip.directionalLayoutMargins = .init(top: 0, leading: 10, bottom: 0, trailing: 10)
                chip.backgroundColor = .tertiarySystemFill
                chip.layer.cornerRadius = 15
                row.addArrangedSubview(chip)
            }
            addArrangedSubview(row)
        }
    }
}

final class DanmakuGlobalRuleCell: DanmakuGlobalCell {
    private let badge = DanmakuGlobalCell.label(nil, .caption2)
    private let pattern = DanmakuGlobalCell.label(nil)
    private let comment = DanmakuGlobalCell.label(nil, .caption1, color: .secondaryLabel)
    private let pill: UIStackView

    init() {
        pill = Self.stack([badge])
        pill.isLayoutMarginsRelativeArrangement = true
        pill.directionalLayoutMargins = .init(top: 2, leading: 6, bottom: 2, trailing: 6)
        pill.layer.cornerRadius = 9
        badge.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .semibold))
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        pattern.numberOfLines = 2
        comment.numberOfLines = 2
        super.init(Self.stack([Self.stack([pill, pattern], spacing: 6), comment], vertical: true, spacing: 4), reuse: "rule")
        isAccessibilityElement = true
    }

    func configure(_ rule: CloudDanmakuFilterRule) {
        let (title, color): (String, UIColor) = switch rule.kind {
        case .keyword: (String(localized: "Keyword"), .systemBlue)
        case .regex: (String(localized: "Regex"), .systemPurple)
        case .userHash: (String(localized: "User"), .systemOrange)
        case nil: (String(localized: "Other"), .secondaryLabel)
        }
        badge.text = title
        badge.textColor = color
        pill.backgroundColor = color.withAlphaComponent(0.12)
        pattern.text = rule.filter
        pattern.font = rule.isRegex || rule.kind == .userHash
            ? UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
            : .preferredFont(forTextStyle: .body)
        comment.text = rule.comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        comment.isHidden = comment.text?.isEmpty != false
        accessibilityLabel = [title, rule.filter, comment.text].compactMap { $0 }.joined(separator: ", ")
    }
}
