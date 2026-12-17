import UIKit

@MainActor
final class BangumiScheduleDayStrip: UIScrollView {
    private let stack = UIStackView()
    private var buttons: [DayButton] = []
    private var revealSelection = false
    var onSelect: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        stack.alignment = .center
        stack.spacing = AppSpacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let height = buttons.map { $0.intrinsicContentSize.height }.max() ?? 0
        return CGSize(width: UIView.noIntrinsicMetric, height: height > 0 ? height + 4 : 0)
    }

    func configure(days: [PGCTimelineDay], selectedID: String?) {
        let changed = buttons.map(\.dayID) != days.map(\.id)
        if changed || buttons.first(where: \.isSelected)?.dayID != selectedID {
            revealSelection = true
        }
        if changed {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = days.map { day in
                let id = day.id
                let button = DayButton(dayID: id)
                button.addAction(UIAction { [weak self] _ in self?.onSelect?(id) }, for: .touchUpInside)
                stack.addArrangedSubview(button)
                return button
            }
        }
        for (button, day) in zip(buttons, days) {
            button.configure(day, selected: day.id == selectedID)
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard revealSelection, bounds.width > 0, let selected = buttons.first(where: \.isSelected) else { return }
        stack.layoutIfNeeded()
        revealSelection = false
        let rect = selected.convert(selected.bounds, to: self)
        scrollRectToVisible(rect.insetBy(dx: -AppSpacing.s, dy: 0), animated: false)
    }
}

@MainActor
private final class DayButton: UIButton {
    let dayID: String
    private let weekday = UILabel()
    private let date = UILabel()
    private let today = SchedulePillLabel()
    private let stack = UIStackView()

    init(dayID: String) {
        self.dayID = dayID
        super.init(frame: .zero)
        layer.cornerRadius = AppRadius.control
        layer.cornerCurve = .continuous
        stack.addArrangedSubview(weekday)
        stack.addArrangedSubview(date)
        stack.addArrangedSubview(today)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: max(58, ceil(size.width) + 20), height: max(44, ceil(size.height) + 12))
    }

    func configure(_ day: PGCTimelineDay, selected: Bool) {
        let fill = UIColor(AccentStore.shared.badgeFill)
        backgroundColor = selected ? fill : .tertiarySystemFill
        weekday.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .semibold))
        weekday.text = BangumiScheduleWindow.weekdayShortLabel(for: day.dayOfWeek)
        weekday.textColor = selected ? .white : .label
        date.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
        date.text = day.date
        date.textColor = selected ? .white.withAlphaComponent(0.88) : .secondaryLabel
        today.isHidden = !day.isTodayDay
        today.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 9, weight: .bold))
        today.configure(text: String(localized: "Today"), textColor: selected ? .biliAccent : .white,
                        backgroundColor: selected ? .white : fill)
        isSelected = selected
        accessibilityTraits = selected ? [.button, .selected] : .button
        accessibilityLabel = [weekday.text, date.text, day.isTodayDay ? today.text : nil]
            .compactMap { $0 }.joined(separator: ", ")
        invalidateIntrinsicContentSize()
    }
}
