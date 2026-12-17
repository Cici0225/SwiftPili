import UIKit

struct LibraryPageHistoryHeader {
    let kind: HistoryItemKind
    let paused: Bool
    let updating: Bool
    let onSelect: (HistoryItemKind) -> Void
    let onResume: () -> Void
    let onContinue: () -> Void
}

@MainActor
final class LibraryPageHistoryBar: UIStackView {
    private let filters = PillBarView<HistoryItemKind>()
    private lazy var filterHeight = filters.heightAnchor.constraint(equalToConstant: 44)
    private let banner = UIStackView()
    private let icon = UIImageView(image: UIImage(systemName: "eye.slash.fill"))
    private let resume = UIButton(type: .system)
    private var onResume: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        addArrangedSubview(filters)
        filterHeight.isActive = true
        addArrangedSubview(banner)
        banner.spacing = AppSpacing.s
        banner.isLayoutMarginsRelativeArrangement = true
        banner.directionalLayoutMargins = .init(top: AppSpacing.xs, leading: AppSpacing.l,
                                                bottom: AppSpacing.xs, trailing: AppSpacing.l)
        icon.preferredSymbolConfiguration = .init(textStyle: .footnote)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false
        let label = UILabel()
        label.text = String(localized: "Watch history is paused. New views won't be recorded.")
        label.textColor = .secondaryLabel
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        resume.setTitle(String(localized: "Resume"), for: .normal)
        resume.titleLabel?.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .semibold)
        )
        resume.titleLabel?.adjustsFontForContentSizeCategory = true
        resume.setContentHuggingPriority(.required, for: .horizontal)
        resume.setContentCompressionResistancePriority(.required, for: .horizontal)
        let tapHeight = resume.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        tapHeight.priority = .defaultHigh
        tapHeight.isActive = true
        resume.addAction(UIAction { [weak self] _ in
            guard let self, !self.banner.isHidden, self.resume.isEnabled else { return }
            self.onResume?()
        }, for: .touchUpInside)
        banner.addArrangedSubview(icon)
        banner.addArrangedSubview(label)
        banner.addArrangedSubview(resume)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (bar: LibraryPageHistoryBar, _) in
            bar.updateMetrics()
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateMetrics() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        banner.axis = large ? .vertical : .horizontal
        banner.alignment = large ? .leading : .center
        icon.isHidden = large
        filterHeight.constant = max(44, filters.intrinsicBarHeight(for: .filterChip, verticalInset: 6))
    }

    func configure(_ header: LibraryPageHistoryHeader, accent: UIColor) {
        filters.configure(
            entries: HistoryItemKind.allCases.map { .init(id: $0, title: $0.label) },
            selection: header.kind, style: .filterChip, horizontalInset: UnifiedFilterBarMetrics.horizontalInset,
            verticalInset: 6
        ) { kind in
            UISelectionFeedbackGenerator().selectionChanged()
            header.onSelect(kind)
        }
        onResume = header.onResume
        updateMetrics()
        banner.isHidden = !header.paused
        icon.tintColor = accent
        resume.tintColor = accent
        resume.isEnabled = !header.updating
    }
}

