import UIKit

final class ArticleTypographyController: UIViewController, UIPopoverPresentationControllerDelegate {
    let controls: ArticleTypographyView

    init(preferences: ArticleReaderPreferences, anchor: UIBarButtonItem) {
        controls = ArticleTypographyView(preferences: preferences)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .popover
        popoverPresentationController?.sourceItem = anchor
        popoverPresentationController?.permittedArrowDirections = .up
        popoverPresentationController?.delegate = self
        updateSize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = controls }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateSize()
    }

    private func updateSize() {
        let width = min(320, max(280, controls.bounds.width > 0 ? controls.bounds.width : 300))
        let size = CGSize(width: width, height: controls.contentHeight(width: width))
        if preferredContentSize != size { preferredContentSize = size }
    }

    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }
}

final class ArticleTypographyView: UIScrollView {
    private let preferences: ArticleReaderPreferences
    private let stack = UIStackView()
    private let titleRow = UIStackView()
    private let presets = UIStackView()
    private let fontValue = UILabel()
    private let spacingValue = UILabel()
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    let resetButton = UIButton(type: .system)
    let presetButtons = ArticleTypographyPreset.allCases.map { _ in UIButton(type: .system) }
    let fontSlider = ArticleStepSlider(range: ArticleReaderPreferences.fontScaleRange, step: 0.05)
    let spacingSlider = ArticleStepSlider(range: ArticleReaderPreferences.lineSpacingRange, step: 1)

    init(preferences: ArticleReaderPreferences) {
        self.preferences = preferences
        super.init(frame: .zero)
        contentInsetAdjustmentBehavior = .never
        stack.axis = .vertical
        stack.spacing = 14
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 16, leading: 16, bottom: 16, trailing: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
        ])

        let title = UILabel()
        title.text = String(localized: "Reader Typography")
        title.numberOfLines = 0
        title.font = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: .semibold, traitCollection: traitCollection)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityTraits.insert(.header)
        titleRow.alignment = .center
        titleRow.spacing = 8
        titleRow.addArrangedSubview(title)
        resetButton.setContentHuggingPriority(.required, for: .horizontal)
        resetButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        resetButton.addAction(UIAction { [weak self] _ in
            self?.feedback.impactOccurred()
            self?.preferences.reset()
            self?.refresh()
        }, for: .touchUpInside)
        titleRow.addArrangedSubview(resetButton)
        stack.addArrangedSubview(titleRow)

        presets.distribution = .fillEqually
        presets.spacing = 6
        for (preset, button) in zip(ArticleTypographyPreset.allCases, presetButtons) {
            button.addAction(UIAction { [weak self] _ in
                self?.feedback.impactOccurred()
                self?.preferences.apply(preset)
                self?.refresh()
            }, for: .touchUpInside)
            presets.addArrangedSubview(button)
        }
        stack.addArrangedSubview(presets)
        addSlider(fontSlider, title: String(localized: "Font Size"), value: fontValue,
                  smaller: "textformat.size.smaller", larger: "textformat.size.larger")
        addSlider(spacingSlider, title: String(localized: "Line Spacing"), value: spacingValue,
                  smaller: "line.3.horizontal", larger: "text.alignleft")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: ArticleTypographyView, _) in
            self.refresh()
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func contentHeight(width: CGFloat) -> CGFloat {
        ceil(stack.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                           verticalFittingPriority: .fittingSizeLevel).height)
    }

    private func addSlider(_ slider: ArticleStepSlider, title: String, value: UILabel, smaller: String, larger: String) {
        let label = UILabel()
        label.text = title
        label.numberOfLines = 0
        label.textColor = .secondaryLabel
        label.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: .medium, traitCollection: traitCollection)
        label.adjustsFontForContentSizeCategory = true
        value.font = UIKitFeedFont.systemFont(textStyle: .caption, weight: .semibold,
                                              monospacedDigit: true, traitCollection: traitCollection)
        value.adjustsFontForContentSizeCategory = true
        value.setContentCompressionResistancePriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [label, UIView(), value])
        labels.alignment = .center
        labels.spacing = 4
        let track = UIStackView(arrangedSubviews: [UIImageView(image: UIImage(systemName: smaller)), slider,
                                                   UIImageView(image: UIImage(systemName: larger))])
        track.tintColor = .secondaryLabel
        track.alignment = .center
        track.spacing = 10
        slider.accessibilityLabel = title
        slider.addTarget(self, action: #selector(sliderChanged(_:)), for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [labels, track])
        row.axis = .vertical
        row.spacing = 6
        stack.addArrangedSubview(row)
    }

    @objc private func sliderChanged(_ slider: ArticleStepSlider) {
        let value = slider.steppedValue
        if slider === fontSlider {
            if preferences.fontScale != value { preferences.fontScale = value }
        } else if preferences.lineSpacing != value {
            preferences.lineSpacing = value
        }
        refresh()
    }

    private func refresh() {
        render(preferences.snapshot, accent: .biliAccent)
    }

    func render(_ snapshot: ArticleTypographySnapshot, accent: UIColor) {
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleRow.axis = accessible ? .vertical : .horizontal
        presets.axis = accessible ? .vertical : .horizontal
        func capsule(_ title: String, active: Bool, reset: Bool = false) -> UIButton.Configuration {
            var config = UIButton.Configuration.plain()
            config.cornerStyle = .capsule
            config.contentInsets = .init(top: 6, leading: 6, bottom: 6, trailing: 6)
            config.baseForegroundColor = active || reset ? accent : .secondaryLabel
            config.background.backgroundColor = active ? accent.withAlphaComponent(0.15) : .tertiarySystemFill
            config.background.strokeWidth = active ? 0.8 : 0
            config.background.strokeColor = accent.withAlphaComponent(0.55)
            let font = UIKitFeedFont.systemFont(textStyle: .caption, weight: active ? .semibold : .medium,
                                                traitCollection: traitCollection)
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: font]))
            if reset {
                config.image = UIImage(systemName: "arrow.counterclockwise")
                config.preferredSymbolConfigurationForImage = .init(textStyle: .caption2)
                config.imagePadding = 4
            }
            return config
        }
        resetButton.configuration = capsule(String(localized: "Reset"), active: false, reset: true)
        resetButton.isEnabled = !snapshot.isDefault
        for (preset, button) in zip(ArticleTypographyPreset.allCases, presetButtons) {
            let selected = snapshot.activePreset == preset
            button.configuration = capsule(preset.title, active: selected)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.8
            if selected { button.accessibilityTraits.insert(.selected) }
            else { button.accessibilityTraits.remove(.selected) }
        }
        fontSlider.tintColor = accent
        spacingSlider.tintColor = accent
        fontSlider.value = Float(snapshot.fontScale)
        spacingSlider.value = Float(snapshot.lineSpacing)
        fontValue.text = ArticleReaderPreferences.formattedFontScale(snapshot.fontScale)
        spacingValue.text = ArticleReaderPreferences.formattedLineSpacing(snapshot.lineSpacing)
        fontSlider.accessibilityValue = fontValue.text
        spacingSlider.accessibilityValue = spacingValue.text
    }
}

final class ArticleStepSlider: UISlider {
    private let range: ClosedRange<Double>
    private let step: Double

    init(range: ClosedRange<Double>, step: Double) {
        self.range = range
        self.step = step
        super.init(frame: .zero)
        minimumValue = Float(range.lowerBound)
        maximumValue = Float(range.upperBound)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var steppedValue: Double {
        let steps = ((Double(value) - range.lowerBound) / step).rounded()
        return ((range.lowerBound + steps * step) * 100).rounded() / 100
    }

    override func accessibilityIncrement() { adjust(by: step) }
    override func accessibilityDecrement() { adjust(by: -step) }

    private func adjust(by delta: Double) {
        value = Float(steppedValue + delta)
        sendActions(for: .valueChanged)
    }
}
