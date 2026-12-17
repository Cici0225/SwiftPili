import UIKit

@MainActor
enum ArticleBlockView {
    static func makeNativeView(
        block: ArticleBlock, typography style: ArticleTypographySnapshot,
        openURL: @escaping (URL) -> Void, openImage: @escaping () -> Void
    ) -> UIView {
        func textView(
            _ text: AttributedString, size: CGFloat, style: UIFont.TextStyle, spacing: CGFloat,
            weight: UIFont.Weight = .regular, color: UIColor = .label, alignment: NSTextAlignment = .natural
        ) -> ArticleTextView {
            let font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
            return ArticleTextView(text, font: font, color: color, spacing: spacing, alignment: alignment, openURL: openURL)
        }

        switch block {
        case .heading(let text):
            let heading = textView(text, size: style.headingPointSize, style: .title3,
                                   spacing: style.quoteLineSpacing, weight: .semibold)
            heading.textContainerInset.top = 8
            heading.accessibilityTraits.insert(.header)
            return heading
        case .paragraph(let text):
            return textView(text, size: style.bodyPointSize, style: .body, spacing: style.paragraphLineSpacing)
        case .quote(let text):
            let quote = textView(text, size: style.quotePointSize, style: .callout,
                                 spacing: style.quoteLineSpacing, color: .secondaryLabel)
            let rule = UIView()
            rule.backgroundColor = UIColor.biliAccent.withAlphaComponent(0.5)
            rule.layer.cornerRadius = 1.5
            rule.widthAnchor.constraint(equalToConstant: 3).isActive = true
            let row = UIStackView(arrangedSubviews: [rule, quote])
            row.spacing = 10
            row.isLayoutMarginsRelativeArrangement = true
            row.directionalLayoutMargins = .init(top: 2, leading: 0, bottom: 2, trailing: 0)
            return row
        case .listItem(let text):
            let item = textView(text, size: style.bodyPointSize, style: .body, spacing: style.listItemLineSpacing)
            let bullet = UILabel()
            bullet.text = "•"
            bullet.font = item.font
            bullet.textColor = .secondaryLabel
            bullet.setContentHuggingPriority(.required, for: .horizontal)
            bullet.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [bullet, item])
            row.spacing = 8
            row.alignment = .top
            return row
        case .caption(let text):
            return textView(text, size: style.captionPointSize, style: .caption1,
                            spacing: 0, color: .secondaryLabel, alignment: .center)
        case .image(let picture):
            return NativeArticleImage(picture: picture, openImage: openImage)
        }
    }
}

final class ArticleTextView: UITextView, UITextViewDelegate {
    private let openLink: ((URL) -> Void)?

    init(
        _ text: AttributedString, font: UIFont, color: UIColor = .label, spacing: CGFloat = 0,
        alignment: NSTextAlignment = .natural, openURL: ((URL) -> Void)? = nil
    ) {
        openLink = openURL
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        backgroundColor = .clear
        isScrollEnabled = false
        scrollsToTop = false
        isEditable = false
        isSelectable = true
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        paragraph.alignment = alignment
        let value = NSMutableAttributedString(attributedString: NSAttributedString(text))
        value.addAttributes([.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
                            range: NSRange(location: 0, length: value.length))
        attributedText = value
        linkTextAttributes = [.foregroundColor: UIColor.biliAccent]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content, let openLink else { return defaultAction }
        return UIAction { _ in openLink(url) }
    }
}
