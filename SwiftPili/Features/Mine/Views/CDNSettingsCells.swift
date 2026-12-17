import UIKit

extension CDNProvider {
    @MainActor
    func cdnMark() -> UIImageView {
        let style: (symbol: String, tint: UIColor) = switch self {
        case .alibaba: ("square.stack.3d.up.fill", .systemOrange)
        case .tencent: ("server.rack", .systemBlue)
        case .huawei: ("antenna.radiowaves.left.and.right", .systemRed)
        case .baidu: ("cloud.fill", .systemCyan)
        case .other: ("square.grid.2x2.fill", .systemGray)
        case .overseas: ("globe.americas.fill", .systemIndigo)
        }
        let config = UIImage.SymbolConfiguration(textStyle: .footnote)
            .applying(UIImage.SymbolConfiguration(weight: .semibold))
        let mark = UIImageView(image: UIImage(systemName: style.symbol, withConfiguration: config))
        mark.contentMode = .center
        mark.tintColor = .white
        mark.backgroundColor = style.tint
        let highlight = CAGradientLayer()
        highlight.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        highlight.colors = [UIColor.white.withAlphaComponent(0.20).cgColor, UIColor.clear.cgColor]
        mark.layer.addSublayer(highlight)
        mark.clipsToBounds = true
        mark.layer.cornerRadius = AppRadius.thumbnail
        mark.layer.cornerCurve = .continuous
        mark.widthAnchor.constraint(equalToConstant: 28).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return mark
    }
}

extension UITableViewCell {
    func installCDNStack(_ views: [UIView], axis: NSLayoutConstraint.Axis = .horizontal, spacing: CGFloat? = nil) {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = axis
        stack.spacing = spacing ?? (axis == .horizontal ? 12 : 6)
        stack.alignment = axis == .horizontal ? .center : .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
    }
}

@MainActor
enum CDNSettingsCells {
    static func service(_ service: CDNService, selected: Bool, result: CDNTestResult?) -> UITableViewCell {
        let cell = UITableViewCell()
        let check = UIImageView(image: UIImage(systemName: selected ? "checkmark.circle.fill" : "circle",
                                              withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)))
        check.tintColor = selected ? .biliAccent : .tertiaryLabel
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.setContentCompressionResistancePriority(.required, for: .horizontal)
        var views: [UIView] = [check]
        if let provider = service.provider { views.append(provider.cdnMark()) }
        let title = label(service.provider?.title ?? service.label, style: .subheadline, color: .label)
        views.append(title)
        if let result {
            let color: UIColor = result.succeeded && result.speed >= 5 ? .systemGreen
                : result.succeeded && result.speed >= 1 ? .systemOrange : .systemRed
            views.append(CDNBadge(result.displayText, color: color))
        }
        cell.installCDNStack(views)
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = title.text
        cell.accessibilityValue = result?.displayText
        cell.accessibilityTraits = selected ? [.button, .selected] : .button
        return cell
    }

    static func budget(_ initialValue: Double, onChange: @escaping (Double) -> Void) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let name = String(localized: "Probe Data Budget")
        var content = UIListContentConfiguration.valueCell()
        content.text = name
        content.textProperties.numberOfLines = 0
        content.image = UIImage(systemName: "chart.bar")
        content.imageProperties.tintColor = .biliAccent
        content.directionalLayoutMargins = .zero
        content.secondaryText = String(format: "%.1f MB", initialValue)
        content.secondaryTextProperties.font = captionDigits
        content.secondaryTextProperties.color = .secondaryLabel
        let header = UIListContentView(configuration: content)
        let slider = CDNSettingsBudgetSlider()
        slider.minimumTrackTintColor = .biliAccent
        slider.minimumValue = 0.5
        slider.maximumValue = 8
        slider.value = Float(initialValue)
        slider.accessibilityLabel = name
        slider.accessibilityValue = content.secondaryText
        slider.addAction(UIAction { [weak slider, weak header] _ in
            guard let slider, let header else { return }
            let value = CDNSettingsPageState.roundedBudget(Double(slider.value))
            slider.value = Float(value)
            onChange(value)
            content.secondaryText = String(format: "%.1f MB", value)
            slider.accessibilityValue = content.secondaryText
            header.configuration = content
        }, for: .valueChanged)
        cell.installCDNStack([header, slider], axis: .vertical)
        return cell
    }

    static func node(_ best: SmartCDNSelector.NodeReport) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let title = label(String(localized: "Automatically Selected Node"), style: .subheadline, color: .label)
        let color: UIColor = best.latencyMs < 100 ? .systemGreen : best.latencyMs < 300 ? .systemOrange : .systemRed
        let latency = label(String(localized: "\(best.latencyMs) ms"), color: color)
        latency.font = captionDigits
        latency.setContentHuggingPriority(.required, for: .horizontal)
        latency.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)
        let header = UIStackView()
        header.alignment = .center
        header.spacing = 6
        if best.sameISP {
            header.addArrangedSubview(CDNBadge(String(localized: "Same ISP"), color: .systemGreen))
        }
        if best.sameProvince {
            header.addArrangedSubview(CDNBadge(String(localized: "Same Province"), color: .systemGreen))
        }
        header.addArrangedSubview(latency)
        let heading = CDNNodeHeading(title: title, details: header)
        let address = UITextView()
        address.isEditable = false
        address.isSelectable = true
        address.isScrollEnabled = false
        address.backgroundColor = .clear
        address.textContainerInset = .zero
        address.textContainer.lineFragmentPadding = 0
        address.font = captionDigits
        address.adjustsFontForContentSizeCategory = true
        address.textColor = .secondaryLabel
        address.text = ["IP: \(best.ip)", best.isp, best.province].filter { !$0.isEmpty }.joined(separator: " / ")
        cell.installCDNStack([heading, label(CDNHostDisplay.formatted(best.host)), address], axis: .vertical, spacing: 3)
        return cell
    }

    static var captionDigits: UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
    }

    private static func label(_ text: String, style: UIFont.TextStyle = .caption1,
                              color: UIColor = .secondaryLabel) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}

private final class CDNNodeHeading: UIStackView {
    init(title: UILabel, details: UIStackView) {
        super.init(frame: .zero)
        addArrangedSubview(title)
        addArrangedSubview(details)
        spacing = 6
        alignment = .center
        updateLayout()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (heading: CDNNodeHeading, _) in
            heading.updateLayout()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private func updateLayout() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        axis = large ? .vertical : .horizontal
        alignment = large ? .leading : .center
    }
}

private final class CDNBadge: UIStackView {
    init(_ text: String, color: UIColor) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = text
        label.textColor = color
        label.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        )
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)
        addArrangedSubview(label)
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = .init(top: 2, leading: 6, bottom: 2, trailing: 6)
        backgroundColor = color.withAlphaComponent(0.12)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.height, bounds.width) / 2
    }
}

private final class CDNSettingsBudgetSlider: UISlider {
    override func accessibilityIncrement() {
        value += 0.5
        sendActions(for: .valueChanged)
    }

    override func accessibilityDecrement() {
        value -= 0.5
        sendActions(for: .valueChanged)
    }
}
