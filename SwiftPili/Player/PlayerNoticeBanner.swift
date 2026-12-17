import Foundation
import UIKit

@MainActor
struct PlayerNoticeBanner: Equatable, Identifiable {
    let id: UUID
    let text: String
    let actionTitle: String?
    let duration: TimeInterval
    let isResumeNotice: Bool
    let onAction: (@MainActor () -> Void)?

    init(
        id: UUID = UUID(),
        text: String,
        actionTitle: String? = nil,
        duration: TimeInterval = 2.5,
        isResumeNotice: Bool = false,
        onAction: (@MainActor () -> Void)? = nil
    ) {
        self.id = id
        self.text = text
        self.actionTitle = actionTitle
        self.duration = duration
        self.isResumeNotice = isResumeNotice
        self.onAction = onAction
    }

    var isInteractive: Bool {
        actionTitle != nil && onAction != nil
    }

    nonisolated static func == (lhs: PlayerNoticeBanner, rhs: PlayerNoticeBanner) -> Bool {
        lhs.id == rhs.id
            && lhs.text == rhs.text
            && lhs.actionTitle == rhs.actionTitle
            && lhs.duration == rhs.duration
            && lhs.isResumeNotice == rhs.isResumeNotice
    }
}

@MainActor
struct PendingHistoryResumeNotice: Equatable, Sendable {
    let resumedSeconds: TimeInterval
    let partNumber: Int?

    nonisolated static func == (lhs: PendingHistoryResumeNotice, rhs: PendingHistoryResumeNotice) -> Bool {
        lhs.resumedSeconds == rhs.resumedSeconds
            && lhs.partNumber == rhs.partNumber
    }

    func formattedNoticeText() -> String {
        let clampedSeconds = resumedSeconds.isFinite ? max(0, Int(resumedSeconds)) : 0
        let timeText = FormatUtils.duration(clampedSeconds)
        if let partNumber {
            return String(
                format: String(localized: "Resumed P%lld at %@"),
                Int64(partNumber),
                timeText
            )
        }
        return String(
            format: String(localized: "Resumed at %@"),
            timeText
        )
    }
}

@MainActor
final class PlayerNoticeView: UIView {
    private let title = PlayerHUDCapsule.label(.footnote, weight: .medium)
    private let button = UIButton(type: .system)
    private lazy var pill = PlayerHUDCapsule([title, button], spacing: 10, border: 0.16)
    private var onAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "player.noticeBanner"
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.accessibilityIdentifier = "player.noticeBanner.action"
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)
        addSubview(pill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ banner: PlayerNoticeBanner, color: UIColor, action: @escaping () -> Void) {
        title.text = banner.text
        if banner.isInteractive {
            var config = UIButton.Configuration.filled()
            config.title = banner.actionTitle
            config.cornerStyle = .capsule
            config.baseBackgroundColor = color
            config.baseForegroundColor = .white
            config.contentInsets = .init(top: 4, leading: 10, bottom: 4, trailing: 10)
            config.titleTextAttributesTransformer = .init { incoming in
                var result = incoming
                result.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
                return result
            }
            button.configuration = config
            button.isHidden = false
            isUserInteractionEnabled = true
            onAction = action
            pill.insets = interactiveInsets
        } else {
            clearAction()
            pill.insets = .init(top: 6, left: 12, bottom: 6, right: 12)
        }
        setNeedsLayout()
        pill.setNeedsLayout()
        invalidateIntrinsicContentSize()
    }

    func cancelInteraction() {
        onAction = nil
        isUserInteractionEnabled = false
    }

    func clearAction() {
        cancelInteraction()
        button.isHidden = true
        button.configuration = nil
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { pill.sizeThatFits(size) }

    private var interactiveInsets: UIEdgeInsets {
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        return .init(top: 3, left: rtl ? 6 : 14, bottom: 3, right: rtl ? 14 : 6)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !button.isHidden, pill.insets != interactiveInsets {
            pill.insets = interactiveInsets
            pill.setNeedsLayout()
        }
        pill.frame = bounds
    }
}
