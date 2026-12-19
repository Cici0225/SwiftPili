import UIKit

extension SetupWizardPageController {
    func stack(_ items: [UIView], axis: NSLayoutConstraint.Axis = .vertical, spacing: CGFloat = 10) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: items)
        stack.axis = axis
        stack.spacing = spacing
        if axis == .horizontal { stack.alignment = .center }
        return stack
    }

    func columns(_ items: [UIView]) -> UIStackView {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return stack(items) }
        let row = stack(items, axis: .horizontal, spacing: 8)
        row.distribution = .fillEqually
        row.alignment = .fill
        return row
    }

    func label(_ text: String, _ style: UIFont.TextStyle = .body, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        label.textColor = color
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    func symbol(_ name: String, size: CGFloat = 22, color: UIColor = .biliAccent) -> UIImageView {
        let image = UIImageView(image: UIImage(systemName: name))
        image.contentMode = .scaleAspectFit
        image.tintColor = color
        image.widthAnchor.constraint(equalToConstant: size).isActive = true
        image.heightAnchor.constraint(equalToConstant: size).isActive = true
        return image
    }

    func header(_ step: SetupWizardStep) -> UIView {
        let icon = symbol(step.icon, size: 44)
        icon.contentMode = .center
        icon.preferredSymbolConfiguration = .init(pointSize: 22, weight: .semibold)
        icon.backgroundColor = .tertiarySystemFill
        icon.layer.cornerRadius = AppRadius.card
        icon.clipsToBounds = true
        let largeText = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let title = label(step.title, .title1)
        title.font = .systemFont(ofSize: title.font.pointSize, weight: .bold)
        let subtitle = label(step.subtitle, .subheadline, color: .secondaryLabel)
        let copy = stack([title, subtitle], spacing: 4)
        let header = largeText ? copy : stack([icon, copy], axis: .horizontal, spacing: 12)
        header.isAccessibilityElement = true
        header.accessibilityTraits = .header
        header.accessibilityLabel = "\(step.title). \(step.subtitle)"
        header.accessibilityValue = "\(step.rawValue + 1) / \(SetupWizardStep.allCases.count)"
        return header
    }

    func card(_ title: String, icon: String, rows: [UIView]) -> UIStackView {
        let heading = label(title, .headline)
        heading.accessibilityTraits.insert(.header)
        let header = stack([symbol(icon, size: 18), heading], axis: .horizontal, spacing: 8)
        let panel = stack([header] + rows, spacing: 12)
        panel.isLayoutMarginsRelativeArrangement = true
        panel.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
        panel.backgroundColor = .secondarySystemGroupedBackground
        panel.layer.cornerCurve = .continuous
        panel.layer.cornerRadius = AppRadius.panel
        return panel
    }

    func separated(_ rows: [UIView]) -> [UIView] {
        var result: [UIView] = []
        for row in rows {
            if !result.isEmpty {
                let divider = UIView()
                AppDivider.constraint(for: divider).isActive = true
                divider.backgroundColor = AppDivider.standard.color
                result.append(divider)
            }
            result.append(row)
        }
        return result
    }

    func toggle(_ title: String, _ icon: String, _ key: ReferenceWritableKeyPath<any SetupWizardSettings, Bool>,
                enabledBy gate: KeyPath<any SetupWizardSettings, Bool>? = nil) -> UIView {
        let control = UISwitch()
        control.onTintColor = .biliAccent
        control.accessibilityLabel = title
        let text = label(title)
        text.isAccessibilityElement = false
        let row = stack([symbol(icon, color: .label), text, control], axis: .horizontal)
        let refresh = { [settings, weak row, weak control] in
            let enabled = gate.map { settings[keyPath: $0] } ?? true
            control?.isEnabled = enabled
            control?.isOn = settings[keyPath: key]
            row?.alpha = enabled ? 1 : 0.5
        }
        refresh()
        refreshToggles.append(refresh)
        control.addAction(UIAction { [weak self, weak control] _ in
            guard let self, self.canEdit, let control, control.isEnabled,
                  control.isDescendant(of: self.view) else { return }
            self.settings[keyPath: key] = control.isOn
            self.refreshToggles.forEach { $0() }
            self.refreshPreviews()
        }, for: .valueChanged)
        return row
    }

    func choice(_ title: String, subtitle: String? = nil, swatch: UIColor? = nil,
                selected: Bool, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .custom)
        var items: [UIView] = []
        if let swatch { items.append(symbol("circle.fill", size: 24, color: swatch)) }
        let text = label(title, subtitle == nil ? .body : .subheadline)
        if let subtitle {
            items.append(stack([text, label(subtitle, .caption2, color: .secondaryLabel)], spacing: 2))
            button.layer.borderWidth = selected ? 1.25 : 0
            button.layer.borderColor = UIColor.biliAccent.withAlphaComponent(0.55).cgColor
        } else {
            items.append(text)
        }
        if selected { items.append(symbol("checkmark.circle.fill", size: 19, color: swatch ?? .biliAccent)) }
        let row = stack(items, axis: .horizontal, spacing: 8)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: button.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -9),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        button.accessibilityLabel = title
        button.accessibilityValue = subtitle
        button.backgroundColor = selected ? .tertiarySystemFill : (subtitle == nil ? .clear : .quaternarySystemFill)
        return selectButton(button, selected: selected, action: action)
    }

    func pill(_ title: String, icon: String, selected: Bool, vertical: Bool = false,
              action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.titleLineBreakMode = .byWordWrapping
        config.titleAlignment = .center
        config.image = UIImage(systemName: icon)
        config.imagePlacement = vertical ? .top : .leading
        config.imagePadding = 6
        config.baseBackgroundColor = selected ? .biliAccent : .tertiarySystemFill
        config.baseForegroundColor = selected ? .white : .label
        config.contentInsets = .init(top: 10, leading: 6, bottom: 10, trailing: 6)
        config.cornerStyle = .fixed
        config.background.cornerRadius = vertical ? AppRadius.card : AppRadius.control
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.accessibilityLabel = title
        button.titleLabel?.numberOfLines = 0
        return selectButton(button, selected: selected, action: action)
    }

    private func selectButton(_ button: UIButton, selected: Bool, action: @escaping () -> Void) -> UIButton {
        button.layer.cornerCurve = .continuous
        button.layer.cornerRadius = AppRadius.control
        if selected { button.accessibilityTraits.insert(.selected) }
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, self.canEdit, button?.isDescendant(of: self.view) == true else { return }
            action()
            self.render()
        }, for: .touchUpInside)
        return button
    }
}
