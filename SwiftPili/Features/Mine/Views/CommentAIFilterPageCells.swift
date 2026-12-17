import UIKit

@MainActor
enum CommentAIFilterPageCells {
    static func value(_ title: String, symbol: String? = nil, detail: String? = nil,
                      color: UIColor = .label, enabled: Bool = true) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.valueCell()
        content.text = title
        content.textProperties.numberOfLines = 0
        content.textProperties.color = color
        content.image = symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = color == .systemRed ? .systemRed : .secondaryLabel
        content.secondaryText = detail
        content.secondaryTextProperties.font = .monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        cell.contentConfiguration = content
        cell.contentView.alpha = enabled ? 1 : 0.5
        cell.isUserInteractionEnabled = enabled
        cell.selectionStyle = .none
        if !enabled { cell.accessibilityTraits.insert(.notEnabled) }
        return cell
    }

    static func toggle(_ title: String, symbol: String, value: Bool, enabled: Bool,
                       change: @escaping (Bool) -> Bool) -> UITableViewCell {
        let cell = Self.value(title, symbol: symbol, enabled: enabled)
        let control = UISwitch()
        control.accessibilityLabel = title
        control.isOn = value
        control.isEnabled = enabled
        control.onTintColor = .biliAccent
        control.addAction(UIAction { [weak control] _ in
            guard let control else { return }
            if !control.isEnabled || !change(control.isOn) { control.setOn(value, animated: true) }
        }, for: .valueChanged)
        cell.accessoryView = control
        return cell
    }

    static func author(mid: Int, name: String?) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.text = name ?? "MID \(mid)"
        content.textProperties.numberOfLines = 0
        content.secondaryText = String(localized: "MID \(mid)")
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        content.textToSecondaryTextVerticalPadding = 2
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        return cell
    }

    static func empty() -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        cell.backgroundConfiguration = .clear()
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(systemName: "checkmark.shield")
        empty.text = String(localized: "No Whitelisted Authors")
        empty.secondaryText = String(localized: "Expand a collapsed comment and tap its AI badge to inspect signals or add its author here.")
        cell.contentConfiguration = empty
        return cell
    }
}

final class CommentAIFilterKeywordCell: UITableViewCell {
    let field = UITextField()
    let add = UIButton(type: .system)
    private let submit: (String) -> Bool

    init(kind: CommentAIFilterKeyword, submit: @escaping (String) -> Bool) {
        self.submit = submit
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        isAccessibilityElement = false
        field.placeholder = kind.placeholder
        field.accessibilityLabel = kind.placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.addTarget(self, action: #selector(updateButton), for: .editingChanged)
        field.addTarget(self, action: #selector(commit), for: .editingDidEndOnExit)
        add.setTitle(String(localized: "Add"), for: .normal)
        add.titleLabel?.font = .preferredFont(forTextStyle: .body)
        add.titleLabel?.adjustsFontForContentSizeCategory = true
        add.setContentHuggingPriority(.required, for: .horizontal)
        add.addTarget(self, action: #selector(commit), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [field, add])
        stack.alignment = .center
        stack.spacing = AppSpacing.s
        installCDNStack([stack], axis: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setEnabled(_ enabled: Bool) {
        field.isEnabled = enabled
        updateButton()
    }

    @objc private func updateButton() {
        add.isEnabled = field.isEnabled && !(field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func commit() {
        guard field.isEnabled, submit(field.text ?? "") else { return }
        field.text = ""
        updateButton()
    }
}

private final class CommentAIFilterSlider: UISlider {
    override func accessibilityIncrement() { adjust(5) }
    override func accessibilityDecrement() { adjust(-5) }
    private func adjust(_ amount: Float) {
        guard isEnabled else { return }
        value += amount
        sendActions(for: .valueChanged)
    }
}

final class CommentAIFilterThresholdCell: UITableViewCell {
    private let slider = CommentAIFilterSlider()
    private let header = UIListContentView(configuration: .valueCell())
    private let state: CommentAIFilterPageState

    init(state: CommentAIFilterPageState) {
        self.state = state
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        isAccessibilityElement = false
        slider.minimumValue = 30
        slider.maximumValue = 90
        slider.accessibilityLabel = String(localized: "Custom Threshold")
        slider.addTarget(self, action: #selector(change), for: .valueChanged)
        header.accessibilityElementsHidden = true
        installCDNStack([header, slider], axis: .vertical)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func change() {
        if slider.isEnabled { _ = state.setThreshold(Int(slider.value.rounded())) }
        refresh()
    }

    func refresh() {
        let config = state.store.commentAIFilter
        let value = config.effectiveThreshold
        slider.isEnabled = state.canEdit && config.sensitivitySelection == .custom
        slider.value = Float(CommentAIFilterConfiguration.normalizedCustomThreshold(value))
        slider.accessibilityValue = "\(value)%"
        var content = UIListContentConfiguration.valueCell()
        content.directionalLayoutMargins = .zero
        content.text = slider.accessibilityLabel
        content.textProperties.numberOfLines = 0
        content.image = UIImage(systemName: "slider.horizontal.3")
        content.imageProperties.tintColor = .secondaryLabel
        content.secondaryText = slider.accessibilityValue
        content.secondaryTextProperties.font = .monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        header.configuration = content
    }
}
