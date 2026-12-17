import UIKit

final class ClipboardLinkBanner: RootBottomSurface {
    private let icon = UIImageView(image: UIImage(systemName: "link"))
    private let message = UILabel()
    private let openButton = RootBottomButton(frame: .zero)
    private let dismissButton = RootBottomButton(symbol: "xmark", label: String(localized: "Dismiss"))

    init(showsSurface: Bool) {
        let row = UIStackView()
        super.init(content: row, showsSurface: showsSurface)
        row.alignment = .center
        row.spacing = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.insetsLayoutMarginsFromSafeArea = false
        row.directionalLayoutMargins = .init(top: 10, leading: 14, bottom: 10, trailing: 14)
        icon.preferredSymbolConfiguration = .init(textStyle: .body)
        icon.isAccessibilityElement = false
        message.font = .preferredFont(forTextStyle: .footnote)
        message.adjustsFontForContentSizeCategory = true
        message.setContentHuggingPriority(UILayoutPriority(249), for: .horizontal)
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        openButton.accessibilityLabel = String(localized: "Open")
        row.addArrangedSubview(icon)
        row.addArrangedSubview(message)
        row.addArrangedSubview(openButton)
        row.addArrangedSubview(dismissButton)
    }

    func configure(target: ClipboardLinkTarget, accent: UIColor,
                   open: @escaping () -> Void, dismiss: @escaping () -> Void) {
        icon.tintColor = accent
        message.text = switch target {
        case .music: String(localized: "Music from your clipboard")
        case .video: String(localized: "Video from your clipboard")
        case .liveRoom: String(localized: "Live room from your clipboard")
        case .userSpace: String(localized: "Profile from your clipboard")
        case .moment: String(localized: "Moment from your clipboard")
        case .article: String(localized: "Article from your clipboard")
        case .link: String(localized: "Link from your clipboard")
        }
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "Open")
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = UIFontMetrics(forTextStyle: .footnote)
                .scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
            return attributes
        }
        config.contentInsets = .init(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.cornerStyle = .capsule
        config.background.backgroundColor = accent.withAlphaComponent(0.18)
        config.baseForegroundColor = accent
        openButton.configuration = config
        openButton.action = open
        dismissButton.action = dismiss
    }
}
