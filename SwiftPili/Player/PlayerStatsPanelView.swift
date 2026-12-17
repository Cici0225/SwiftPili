import UIKit

struct PlayerStatsGroup: Equatable {
    struct Row: Equatable {
        let label: String
        let value: String
    }

    let title: String
    var secondary = false
    private(set) var rows: [Row] = []

    mutating func add(_ label: String, _ value: String) {
        rows.append(Row(label: label, value: value))
    }
}

final class PlayerStatsPanelView: UIView {
    private struct Line {
        let name: UILabel?
        let text: UILabel
        let column: Int
    }

    private var labels: [UILabel] = []
    private var lines: [Line] = []
    private var groups: [PlayerStatsGroup] = []
    private var compact = false
    private var labelWidth: CGFloat { compact ? 58 : 74 }
    private var inset: CGFloat { compact ? 6 : 8 }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.72)
        layer.cornerRadius = AppRadius.thumbnail
        layer.cornerCurve = .continuous
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(groups: [PlayerStatsGroup], compact: Bool) {
        guard groups != self.groups || compact != self.compact else { return }
        self.groups = groups
        self.compact = compact
        lines.removeAll(keepingCapacity: true)
        let font = UIFont.monospacedSystemFont(ofSize: compact ? 8 : 10, weight: .regular)
        var index = 0
        func label(_ text: String, alpha: CGFloat, singleLine: Bool = false) -> UILabel {
            if index == labels.count {
                let label = UILabel()
                addSubview(label)
                labels.append(label)
            }
            let label = labels[index]
            index += 1
            label.font = font
            label.textColor = UIColor.white.withAlphaComponent(alpha)
            label.numberOfLines = singleLine ? 1 : 0
            label.adjustsFontSizeToFitWidth = singleLine
            label.minimumScaleFactor = 0.8
            label.lineBreakMode = singleLine ? .byTruncatingTail : .byWordWrapping
            label.text = text
            label.isAccessibilityElement = !singleLine
            label.accessibilityLabel = text
            label.accessibilityValue = nil
            label.accessibilityTraits = .staticText
            return label
        }
        for group in groups where !group.rows.isEmpty {
            let column = compact && group.secondary ? 1 : 0
            let title = label(group.title, alpha: 0.5)
            title.font = .monospacedSystemFont(ofSize: font.pointSize, weight: .semibold)
            title.accessibilityTraits.insert(.header)
            lines.append(Line(name: nil, text: title, column: column))
            for row in group.rows {
                let name = label(row.label, alpha: 0.6, singleLine: true)
                let value = label(row.value, alpha: 1)
                value.accessibilityLabel = row.label
                value.accessibilityValue = row.value.replacingOccurrences(of: "\n", with: ", ")
                lines.append(Line(name: name, text: value, column: column))
            }
        }
        while labels.count > index { labels.removeLast().removeFromSuperview() }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        measure(width: size.width, apply: false)
    }

    override var intrinsicContentSize: CGSize { measure(width: .greatestFiniteMagnitude, apply: false) }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = measure(width: bounds.width, apply: true)
    }

    private func measure(width: CGFloat, apply: Bool) -> CGSize {
        guard !lines.isEmpty, width > 0 else { return .zero }
        let padding = min(inset, width / 2)
        let inner = width - 2 * padding
        let gap = compact ? min(10, inner / 5) : 0
        let available = inner - gap
        var widths: [CGFloat] = [0, 0]
        for line in lines {
            let offset = line.name == nil ? 0 : labelWidth + 4
            widths[line.column] = max(widths[line.column], offset + ceil(line.text.intrinsicContentSize.width))
        }
        // Give unused space from a short column to the one with long host names.
        if widths[0] + widths[1] > available {
            let half = available / 2
            widths[0] = min(widths[0], max(half, available - widths[1]))
            widths[1] = available - widths[0]
        }
        let panelWidth = widths[0] + gap + widths[1] + 2 * padding
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        var y = [padding, padding]
        for line in lines {
            let column = line.column
            let x = padding + (column == 0 ? 0 : widths[0] + gap)
            let w = widths[column]
            let nameWidth = min(labelWidth, w * 0.65)
            let offset = line.name == nil ? 0 : min(nameWidth + 4, w * 0.75)
            let textWidth = max(0, w - offset)
            if y[column] > padding { y[column] += line.name == nil ? (compact ? 4 : 6) : 2 }
            let textSize = line.text.sizeThatFits(CGSize(width: max(1, textWidth), height: .greatestFiniteMagnitude))
            let nameHeight = ceil(line.name?.font.lineHeight ?? 0)
            let height = max(nameHeight, ceil(textSize.height))
            if apply {
                let left = rtl ? bounds.width - x - w : x
                line.name?.textAlignment = rtl ? .left : .right
                line.name?.frame = CGRect(x: rtl ? left + w - nameWidth : left, y: y[column],
                                          width: nameWidth, height: nameHeight)
                line.text.textAlignment = rtl ? .right : .left
                line.text.frame = CGRect(x: rtl ? left : left + offset, y: y[column], width: textWidth, height: height)
            }
            y[column] += height
        }
        return CGSize(width: panelWidth, height: max(y[0], y[1]) + padding)
    }
}
