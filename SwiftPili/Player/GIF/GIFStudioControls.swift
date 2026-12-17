import UIKit

@MainActor
enum GIFStudioUI {
    static func label(_ style: UIFont.TextStyle, color: UIColor = .label, digits: Bool = false) -> UILabel {
        let label = UILabel()
        let font = UIFont.preferredFont(forTextStyle: style)
        label.font = digits ? .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold) : font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.textAlignment = .center
        label.numberOfLines = digits ? 1 : 0
        label.adjustsFontSizeToFitWidth = digits
        label.minimumScaleFactor = 0.7
        return label
    }

    static func stack(_ items: [UIView], vertical: Bool = false, spacing: CGFloat = 10, cardInset: CGFloat? = nil) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: items)
        stack.axis = vertical ? .vertical : .horizontal
        stack.spacing = spacing
        if let inset = cardInset {
            stack.backgroundColor = .secondarySystemGroupedBackground
            stack.layer.cornerRadius = 16
            stack.layer.cornerCurve = .continuous
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = .init(top: inset, leading: inset, bottom: inset, trailing: inset)
        }
        return stack
    }

    static func button(_ title: String, icon: String? = nil, primary: Bool = false, small: Bool = false) -> UIButton {
        var config = primary ? UIButton.Configuration.filled() : .tinted()
        config.title = title
        config.image = icon.flatMap { UIImage(systemName: $0) }
        config.imagePadding = small ? 3 : 8
        config.titleAlignment = .center
        config.cornerStyle = small ? .capsule : .fixed
        config.background.cornerRadius = primary ? 14 : 12
        let padding: CGFloat = small ? 5 : (primary ? 14 : 12)
        config.contentInsets = .init(top: padding, leading: 8, bottom: padding, trailing: 8)
        config.baseBackgroundColor = primary ? .biliAccent : .label
        config.baseForegroundColor = primary ? .white : .label
        let font: UIFont = small ? .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            : .preferredFont(forTextStyle: primary ? .headline : .subheadline)
        config.preferredSymbolConfigurationForImage = .init(font: font)
        config.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = font
            return attributes
        }
        let button = UIButton(configuration: config)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        return button
    }
}

final class GIFStudioControls: UIStackView {
    let timeline = GIFTimelineTrimmer()
    let quality = UISegmentedControl(items: GIFQualityPreset.allCases.map(\.shortLabel))
    let back = GIFStudioUI.button("-15s", icon: "chevron.left", small: true)
    let forward = GIFStudioUI.button("+15s", icon: "chevron.right", small: true)
    let generate = GIFStudioUI.button(String(localized: "Generate GIF"), icon: "sparkles.rectangle.stack", primary: true)
    let cancel = GIFStudioUI.button(String(localized: "Cancel"))
    let retry = GIFStudioUI.button(String(localized: "Retry"), primary: true)
    let progress = UIProgressView(progressViewStyle: .default)
    let startTime = GIFStudioUI.label(.caption2, digits: true)
    let endTime = GIFStudioUI.label(.caption2, digits: true)
    private let duration = GIFStudioUI.button("", small: true)
    private let windowLabel = GIFStudioUI.label(.caption2, color: .secondaryLabel, digits: true)
    private let percent = GIFStudioUI.label(.subheadline, color: .biliAccent, digits: true)
    private let error = GIFStudioUI.label(.caption1, color: .systemRed)
    private let streamError = GIFStudioUI.label(.subheadline, color: .secondaryLabel)
    private lazy var shift = GIFStudioUI.stack([back, windowLabel, forward], spacing: 4)
    private lazy var trim = GIFStudioUI.stack([shift, timeline, fineTune(), quality], vertical: true, spacing: 12, cardInset: 14)
    private lazy var generating = progressCard()
    private lazy var failure = retryCard()
    private weak var session: VideoGIFCreatorSession?

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        spacing = 12
        forward.configuration?.imagePlacement = .trailing
        windowLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        duration.isUserInteractionEnabled = false
        duration.configuration?.baseForegroundColor = .biliAccent
        duration.configuration?.baseBackgroundColor = .biliAccent
        duration.setContentHuggingPriority(.required, for: .horizontal)
        duration.setContentCompressionResistancePriority(.required, for: .horizontal)
        quality.accessibilityLabel = String(localized: "Quality")
        quality.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeline.heightAnchor.constraint(equalToConstant: 52).isActive = true
        for item in [trim, error, generate] { addArrangedSubview(item) }
        quality.addAction(UIAction { [weak self] _ in
            guard let self, let session, !session.isGenerating else { return }
            let index = quality.selectedSegmentIndex
            guard GIFQualityPreset.allCases.indices.contains(index) else { return }
            session.qualityPreset = GIFQualityPreset.allCases[index]
        }, for: .valueChanged)
        back.addAction(UIAction { [weak self] _ in self?.session?.shiftTimelineWindow(by: -15) }, for: .primaryActionTriggered)
        forward.addAction(UIAction { [weak self] _ in self?.session?.shiftTimelineWindow(by: 15) }, for: .primaryActionTriggered)
        generate.addAction(UIAction { [weak self] _ in
            self?.timeline.finish()
            self?.session?.startGIFGeneration()
        }, for: .primaryActionTriggered)
        cancel.addAction(UIAction { [weak self] _ in self?.session?.cancelGIFGeneration() }, for: .primaryActionTriggered)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func fineTune() -> UIView {
        func group(_ name: String, _ value: UILabel, start: Bool) -> UIView {
            let label = GIFStudioUI.label(.caption2, color: .secondaryLabel)
            label.text = name
            let titles = GIFStudioUI.stack([label, value], spacing: 4)
            let buttons = GIFStudioUI.stack([], spacing: 6)
            buttons.distribution = .fillEqually
            for delta in [-0.2, 0.2] {
                let title = delta < 0 ? "-0.2s" : "+0.2s"
                let button = GIFStudioUI.button(title, small: true)
                button.accessibilityLabel = "\(name) \(title)"
                button.addAction(UIAction { [weak self] _ in
                    guard let session = self?.session, !session.isGenerating else { return }
                    if start { session.nudgeStart(by: delta) } else { session.nudgeEnd(by: delta) }
                }, for: .primaryActionTriggered)
                buttons.addArrangedSubview(button)
            }
            let group = GIFStudioUI.stack([titles, buttons], vertical: true, spacing: 4)
            group.alignment = .center
            return group
        }
        let first = group(String(localized: "Start"), startTime, start: true)
        let last = group(String(localized: "End"), endTime, start: false)
        let row = GIFStudioUI.stack([first, duration, last], spacing: 6)
        row.alignment = .center
        first.widthAnchor.constraint(equalTo: last.widthAnchor).isActive = true
        return row
    }

    private func progressCard() -> UIView {
        let title = GIFStudioUI.label(.subheadline)
        title.text = String(localized: "Generating GIF…")
        title.textAlignment = .natural
        progress.progressTintColor = .biliAccent
        return GIFStudioUI.stack([GIFStudioUI.stack([title, percent]), progress, cancel], vertical: true, cardInset: 14)
    }

    private func retryCard() -> UIView {
        let image = UIImageView(image: UIImage(systemName: "exclamationmark.triangle.fill",
                                                withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2)))
        image.tintColor = .systemOrange
        let card = GIFStudioUI.stack([image, streamError, retry], vertical: true, spacing: 12, cardInset: 20)
        card.alignment = .center
        return card
    }

    func configure(_ session: VideoGIFCreatorSession) {
        self.session = session
        let failed = session.streamErrorMessage != nil
        // Removing the inactive cards avoids UIStackView's zero-height constraint on a fixed-height timeline.
        if failed {
            if failure.superview == nil {
                trim.removeFromSuperview()
                generating.removeFromSuperview()
                addArrangedSubview(failure)
            }
        } else {
            failure.removeFromSuperview()
            if trim.superview == nil { insertArrangedSubview(trim, at: 0) }
            if session.isGenerating {
                if generating.superview == nil { addArrangedSubview(generating) }
            } else {
                generating.removeFromSuperview()
            }
        }
        streamError.text = session.streamErrorMessage
        trim.isUserInteractionEnabled = !session.isGenerating
        trim.alpha = session.isGenerating ? 0.65 : 1
        shift.isHidden = session.effectiveDuration <= VideoGIFCreatorSession.maxTimelineWindow
        back.isEnabled = session.windowStart > 0.01
        forward.isEnabled = session.windowEnd < session.effectiveDuration - 0.01
        windowLabel.text = VideoGIFCreatorSession.formatTimestamp(session.windowStart) + " - "
            + VideoGIFCreatorSession.formatTimestamp(session.windowEnd)
        timeline.configure(session)
        startTime.text = VideoGIFCreatorSession.formatTimestamp(session.timeRange.start)
        endTime.text = VideoGIFCreatorSession.formatTimestamp(session.timeRange.end)
        duration.configuration?.title = String(format: "%.1fs", session.timeRange.duration)
        quality.selectedSegmentIndex = GIFQualityPreset.allCases.firstIndex(of: session.qualityPreset) ?? 0
        error.text = session.generationErrorMessage
        error.isHidden = failed || session.generationErrorMessage == nil
        generate.isHidden = failed || session.isGenerating
        generate.isEnabled = session.resolvedAsset != nil && !session.isLoadingStream && !session.isGenerating
        let value = session.generationProgress.isFinite ? min(1, max(0, session.generationProgress)) : 0
        progress.progress = Float(value)
        percent.text = "\(Int(round(value * 100)))%"
    }

    func detach() {
        timeline.detach()
        session = nil
    }
}
