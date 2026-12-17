import UIKit

extension UIView {
    func applyDownloadsCardStyle() {
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerCurve = .continuous
        layer.cornerRadius = AppRadius.card
    }
}

final class DownloadsOverviewView: UIView {
    private let icon = UIImageView(image: UIImage(systemName: "internaldrive"))
    private let summary = UILabel()
    private let capacity = UILabel()
    private let track = UIView()
    private let fill = UIView()
    private var fraction: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityIdentifier = "downloads.overview"
        icon.contentMode = .scaleAspectFit
        summary.numberOfLines = 0
        capacity.numberOfLines = 0
        capacity.textColor = .secondaryLabel
        track.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.18)
        track.layer.cornerRadius = 2.5
        fill.layer.cornerRadius = 2.5
        addSubview(icon)
        addSubview(summary)
        addSubview(capacity)
        addSubview(track)
        track.addSubview(fill)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self,
                                 UITraitHorizontalSizeClass.self]) { (view: DownloadsOverviewView, _) in
            view.updateStyle()
        }
        updateStyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateStyle() {
        applyDownloadsCardStyle()
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UIKitFeedFont.systemFont(
            textStyle: .caption, weight: .semibold, traitCollection: traitCollection
        ))
        summary.font = UIKitFeedFont.font(for: .libraryRowTitle, weight: .semibold, monospacedDigit: true, traitCollection: traitCollection)
        capacity.font = UIKitFeedFont.font(for: .libraryRowMeta, monospacedDigit: true, traitCollection: traitCollection)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func configure(_ metrics: OfflineStorageOverviewMetrics, accent: UIColor) {
        icon.tintColor = accent
        fill.backgroundColor = accent
        fraction = CGFloat(metrics.offlineFraction)
        let count = String(format: String(localized: "%lld videos"), metrics.completedCount)
        summary.text = "\(DownloadsView.byteString(metrics.offlineBytes))  \(count)"
        capacity.text = metrics.availableBytes.map {
            String(format: String(localized: "%@ available"), DownloadsView.byteString($0))
        }
        capacity.isHidden = capacity.text == nil
        track.isHidden = metrics.availableBytes == nil
        accessibilityLabel = [summary.text, capacity.text].compactMap { $0 }.joined(separator: ", ")
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        layout(width: size.width, apply: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = layout(width: bounds.width, apply: true)
    }

    private func layout(width: CGFloat, apply: Bool) -> CGSize {
        let inset = AppSpacing.m
        let top = AppSpacing.m
        let content = max(0, width - 2 * inset)
        let symbol = icon.intrinsicContentSize.width
        let offset = symbol + AppSpacing.s
        let available = capacity.isHidden ? 0 : capacity.intrinsicContentSize.width
        let stacked = available > 0 && offset + summary.intrinsicContentSize.width + AppSpacing.s + available > content
        let remaining = max(1, content - offset - (stacked || available == 0 ? 0 : available + AppSpacing.s))
        let first = ceil(max(summary.sizeThatFits(.init(width: remaining, height: .greatestFiniteMagnitude)).height,
                             icon.intrinsicContentSize.height))
        let second = stacked ? ceil(capacity.sizeThatFits(.init(width: remaining, height: .greatestFiniteMagnitude)).height) : 0
        let barY = top + first + (stacked ? second + AppSpacing.xs : 0)
        if apply {
            let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            icon.frame = CGRect(x: rtl ? width - inset - symbol : inset, y: top, width: symbol, height: ceil(summary.font.lineHeight))
            summary.frame = CGRect(x: rtl ? width - inset - offset - remaining : inset + offset,
                                   y: top, width: remaining, height: first)
            let labelWidth = stacked ? remaining : min(available, content)
            capacity.frame = CGRect(x: stacked ? summary.frame.minX : (rtl ? inset : width - inset - labelWidth),
                                    y: stacked ? top + first + AppSpacing.xs : top,
                                    width: labelWidth, height: stacked ? second : first)
            track.frame = CGRect(x: inset, y: barY + AppSpacing.s, width: content, height: 5)
            let filled = fraction > 0 ? min(content, max(6, content * fraction)) : 0
            fill.frame = CGRect(x: rtl ? content - filled : 0, y: 0, width: filled, height: 5)
        }
        return CGSize(width: width, height: barY + top + (track.isHidden ? 0 : AppSpacing.s + 5))
    }
}

final class DownloadsModeControl: UISegmentedControl {
    var onChange: ((DownloadBrowseMode) -> Void)?

    init() {
        super.init(items: DownloadBrowseMode.allCases.map(\.label))
        accessibilityIdentifier = "downloads.browseMode"
        accessibilityLabel = String(localized: "Browse Mode")
        addTarget(self, action: #selector(selectionChanged), for: .valueChanged)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func select(_ mode: DownloadBrowseMode) {
        selectedSegmentIndex = DownloadBrowseMode.allCases.firstIndex(of: mode) ?? 0
    }

    @objc private func selectionChanged() {
        guard DownloadBrowseMode.allCases.indices.contains(selectedSegmentIndex) else { return }
        onChange?(DownloadBrowseMode.allCases[selectedSegmentIndex])
    }
}

struct DownloadsBatchSummary: Equatable {
    let selectedCount: Int
    let playableCount: Int
    let selectedBytes: Int64
}

final class DownloadsBatchView: UIView {
    let play = UIButton(type: .system)
    let delete = UIButton(type: .system)
    private let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private let buttons = UIStackView()
    private var summary: DownloadsBatchSummary?
    private var accent: UIColor?
    var onPlay: (() -> Void)?
    var onDelete: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        backdrop.layer.cornerCurve = .continuous
        backdrop.layer.cornerRadius = AppRadius.card
        backdrop.clipsToBounds = true
        addSubview(backdrop)
        buttons.spacing = AppSpacing.s
        addSubview(buttons)
        buttons.addArrangedSubview(play)
        buttons.addArrangedSubview(delete)
        delete.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        play.accessibilityIdentifier = "downloads.batchPlay"
        delete.accessibilityIdentifier = "downloads.batchDelete"
        play.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .touchUpInside)
        delete.addAction(UIAction { [weak self] _ in self?.onDelete?() }, for: .touchUpInside)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (bar: DownloadsBatchView, _) in bar.updateStyle()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ summary: DownloadsBatchSummary, accent: UIColor) {
        guard self.summary != summary || self.accent != accent else { return }
        self.summary = summary
        self.accent = accent
        updateStyle()
    }

    private func updateStyle() {
        guard let summary, let accent else { return }
        let titleFont = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: .semibold, traitCollection: traitCollection)
        let subtitleFont = UIKitFeedFont.systemFont(textStyle: .caption2, monospacedDigit: true, traitCollection: traitCollection)
        let titleStyle = UIConfigurationTextAttributesTransformer { incoming in
            var result = incoming
            result.font = titleFont
            return result
        }
        var playConfig = UIButton.Configuration.filled()
        playConfig.baseBackgroundColor = accent
        playConfig.title = String(format: String(localized: "Play Selected (%lld)"), summary.playableCount)
        playConfig.titleTextAttributesTransformer = titleStyle
        playConfig.contentInsets = .init(top: 10, leading: AppSpacing.s, bottom: 10, trailing: AppSpacing.s)
        playConfig.image = UIImage(systemName: "play.fill")
        playConfig.imagePadding = AppSpacing.xs
        play.configuration = playConfig
        play.isEnabled = summary.playableCount > 0

        var deleteConfig = UIButton.Configuration.tinted()
        deleteConfig.baseForegroundColor = .systemRed
        deleteConfig.baseBackgroundColor = .systemRed
        deleteConfig.title = String(format: String(localized: "Delete (%lld)"), summary.selectedCount)
        deleteConfig.titleTextAttributesTransformer = titleStyle
        deleteConfig.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var result = incoming
            result.font = subtitleFont
            return result
        }
        deleteConfig.contentInsets = .init(top: 6, leading: AppSpacing.s, bottom: 6, trailing: AppSpacing.s)
        deleteConfig.subtitle = summary.selectedBytes > 0 ? DownloadsView.byteString(summary.selectedBytes) : nil
        deleteConfig.titleAlignment = .center
        deleteConfig.image = UIImage(systemName: "trash")
        deleteConfig.imagePadding = AppSpacing.xs
        delete.configuration = deleteConfig
        delete.isEnabled = summary.selectedCount > 0
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let inset = 2 * AppSpacing.s
        let width = max(1, size.width - inset)
        let stacked = play.intrinsicContentSize.width + delete.intrinsicContentSize.width + buttons.spacing > width
        let proposed = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let playHeight = max(44, play.sizeThatFits(proposed).height)
        let deleteHeight = max(44, delete.sizeThatFits(proposed).height)
        let height = stacked ? playHeight + buttons.spacing + deleteHeight : max(playHeight, deleteHeight)
        return CGSize(width: size.width, height: ceil(height) + inset)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        let frame = bounds.insetBy(dx: AppSpacing.s, dy: AppSpacing.s)
        let stacked = play.intrinsicContentSize.width + delete.intrinsicContentSize.width + buttons.spacing > frame.width
        buttons.axis = stacked ? .vertical : .horizontal
        buttons.frame = frame
    }
}
