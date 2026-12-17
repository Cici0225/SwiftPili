import UIKit

extension DanmakuAreaPreset {
    var globalTitle: String {
        switch self {
        case .quarter: String(localized: "1/4 Screen")
        case .half: String(localized: "Half Screen")
        case .threeQuarters: String(localized: "3/4 Screen")
        case .full: String(localized: "Full Screen Area")
        }
    }
}

extension DanmakuSpeedPreset {
    var globalTitle: String {
        switch self {
        case .verySlow: String(localized: "DanmakuSpeedVerySlow")
        case .slow: String(localized: "DanmakuSpeedSlow")
        case .standard: String(localized: "DanmakuSpeedStandard")
        case .fast: String(localized: "DanmakuSpeedFast")
        case .veryFast: String(localized: "DanmakuSpeedVeryFast")
        }
    }
}

@MainActor
class DanmakuGlobalCell: UITableViewCell {
    init(_ body: UIView, reuse: String? = nil) {
        super.init(style: .default, reuseIdentifier: reuse)
        selectionStyle = .none
        backgroundColor = .secondarySystemGroupedBackground
        isAccessibilityElement = false
        body.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(body)
        let guide = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            body.topAnchor.constraint(equalTo: guide.topAnchor),
            body.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func label(_ text: String?, _ style: UIFont.TextStyle = .body, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = color
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    static func stack(_ views: [UIView], vertical: Bool = false, spacing: CGFloat = 8) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .fill : .center
        stack.spacing = spacing
        return stack
    }

    static func heading(_ title: String, _ symbol: String) -> UIStackView {
        let image = UIImageView(image: UIImage(systemName: symbol))
        image.tintColor = .secondaryLabel
        image.contentMode = .center
        image.widthAnchor.constraint(equalToConstant: 26).isActive = true
        return stack([image, label(title)], spacing: 12)
    }
}

final class DanmakuGlobalChoices: DanmakuGlobalCell {
    private let header: UIStackView
    private let buttons: [DanmakuPanelPill]
    private let choices: UIStackView
    private let layout: UIStackView
    private let types: Bool
    private let fallback = DanmakuGlobalCell.label(nil, .caption1, color: .secondaryLabel)

    init(_ title: String, symbol: String, titles: [String], icons: [String] = [], select: @escaping (Int) -> Void) {
        types = !icons.isEmpty
        header = Self.heading(title, symbol)
        buttons = titles.enumerated().map { index, text in
            let button = DanmakuPanelPill(text, symbol: icons.isEmpty ? nil : icons[index], overlay: false)
            button.addAction(UIAction { _ in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                select(index)
            }, for: .touchUpInside)
            return button
        }
        choices = Self.stack(buttons, spacing: types ? 6 : 5)
        choices.distribution = .fillEqually
        choices.alignment = .fill
        header.addArrangedSubview(fallback)
        layout = Self.stack([header, choices], vertical: true)
        super.init(layout)
    }

    func update(_ selection: [Bool], custom: String? = nil) {
        for (button, active) in zip(buttons, selection) { button.update(active: active, accent: .biliAccent) }
        fallback.text = custom
        fallback.isHidden = custom == nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        let width = contentView.layoutMarginsGuide.layoutFrame.width
        if width > 0 {
            let size = UIView.layoutFittingCompressedSize
            let natural = buttons.map { $0.systemLayoutSizeFitting(size).width }.max() ?? 0
            let required = (natural + choices.spacing) * CGFloat(buttons.count) - choices.spacing
            let inline = types && required + header.systemLayoutSizeFitting(size).width + 20 <= width
            layout.axis = inline ? .horizontal : .vertical
            layout.alignment = inline ? .center : .fill
            choices.axis = required * 0.78 > width ? .vertical : .horizontal
        }
        super.layoutSubviews()
    }
}

final class DanmakuGlobalStepper: DanmakuGlobalCell {
    private let control: DanmakuPanelStepper

    init(_ title: String, symbol: String, range: ClosedRange<Double>, step: Double, commit: @escaping (Double) -> Void) {
        control = DanmakuPanelStepper(overlay: false, range: range, step: step)
        control.onChange = commit
        super.init(Self.stack([Self.heading(title, symbol), control]))
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .adjustable
    }

    func update(_ value: Double) {
        // The global row supplies its own full-size title alongside the compact player control.
        control.update(title: "", value: value, accent: .biliAccent)
        accessibilityValue = control.accessibilityValue
    }

    override func accessibilityIncrement() { control.accessibilityIncrement() }
    override func accessibilityDecrement() { control.accessibilityDecrement() }
}
