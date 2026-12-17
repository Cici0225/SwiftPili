import UIKit

struct ArticleReaderHeader {
    struct Content: Hashable, Sendable {
        var title: String?
        var banner: ArticlePicture?
        var author: DetailAuthor?
        var reads: Int?
    }

    let content: Content
    let relationship: DetailAuthorRelationship.Presentation
    let onAuthor: () -> Void
    let onFollow: () -> Void
    let onRetry: () -> Void

    @MainActor
    func makeNativeView(accessibilitySize: Bool) -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = AppSpacing.l

        if let banner = content.banner {
            stack.addArrangedSubview(NativeArticleImage(picture: banner, fallbackAspect: 2.5))
        }
        if let title = content.title, !title.isEmpty {
            let font = UIKitFeedFont.systemFont(textStyle: .title2, weight: .bold, traitCollection: stack.traitCollection)
            let titleLabel = ArticleTextView(AttributedString(title), font: font)
            titleLabel.accessibilityTraits.insert(.header)
            stack.addArrangedSubview(titleLabel)
        }
        if let author = content.author {
            stack.addArrangedSubview(makeAuthorRow(author, vertical: accessibilitySize))
        }
        if let views = content.reads {
            let reads = UILabel()
            reads.text = String(localized: "\(FormatUtils.viewCount(views)) reads")
            reads.font = .preferredFont(forTextStyle: .caption1)
            reads.textColor = .secondaryLabel
            reads.adjustsFontForContentSizeCategory = true
            stack.addArrangedSubview(reads)
        }
        let divider = UIView()
        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        stack.addArrangedSubview(divider)
        return stack
    }

    @MainActor
    private func makeAuthorRow(_ author: DetailAuthor, vertical: Bool) -> UIView {
        let profile = UIControl()
        profile.addAction(UIAction { _ in onAuthor() }, for: .touchUpInside)
        profile.isAccessibilityElement = true
        profile.accessibilityTraits = .button
        profile.accessibilityLabel = author.name
        profile.isEnabled = author.mid > 0
        let avatar = UIImageView()
        avatar.layer.cornerRadius = 18
        let request = UIKitCoverPipeline.avatarRequest(
            urlString: author.avatarURL, pointSize: 36, scale: UIKitCoverPipeline.resolvedDisplayScale(for: avatar)
        )
        var activeRequest: UIKitCoverPipeline.CoverRequest?
        UIKitCoverPipeline.apply(to: avatar, request: request, activeRequest: &activeRequest,
                                 placeholderImage: UIImage(systemName: "person.crop.circle"))
        let name = UILabel()
        name.text = author.name
        name.font = UIKitFeedFont.font(for: .screenOwner, weight: .medium, traitCollection: name.traitCollection)
        name.textColor = .label
        name.numberOfLines = 0
        name.adjustsFontForContentSizeCategory = true
        let profileStack = UIStackView(arrangedSubviews: [avatar, name])
        profileStack.isUserInteractionEnabled = false
        profileStack.spacing = 10
        profileStack.alignment = .center
        profile.addSubview(profileStack)
        profileStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            profileStack.leadingAnchor.constraint(equalTo: profile.leadingAnchor),
            profileStack.trailingAnchor.constraint(equalTo: profile.trailingAnchor),
            profileStack.topAnchor.constraint(equalTo: profile.topAnchor),
            profileStack.bottomAnchor.constraint(equalTo: profile.bottomAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 36), avatar.heightAnchor.constraint(equalToConstant: 36),
            profile.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        var config = UIButton.Configuration.plain()
        let action: () -> Void
        let enabled: Bool
        switch relationship {
        case .hidden:
            return profile
        case .failed:
            config.image = UIImage(systemName: "arrow.clockwise")
            config.imagePadding = 6
            config.title = String(localized: "Retry")
            action = onRetry
            enabled = true
        case .ready(let following, let isMutating):
            config.title = following ? String(localized: "Following") : String(localized: "+ Follow")
            config.baseForegroundColor = following ? .secondaryLabel : .white
            config.background.backgroundColor = following ? .tertiarySystemFill : .biliAccent
            config.cornerStyle = .capsule
            config.contentInsets = .init(top: 6, leading: 14, bottom: 6, trailing: 14)
            action = onFollow
            enabled = !isMutating
        }
        let row = UIStackView(arrangedSubviews: [profile])
        row.axis = vertical ? .vertical : .horizontal
        row.alignment = vertical ? .leading : .center
        row.spacing = vertical ? AppSpacing.xs : 10
        if vertical { profile.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true }
        let font = UIKitFeedFont.font(for: .controlLabel, weight: .semibold, traitCollection: row.traitCollection)
        config.titleTextAttributesTransformer = .init { incoming in
            var result = incoming
            result.font = font
            return result
        }
        let button = UIButton(configuration: config)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.isEnabled = enabled
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)
        row.addArrangedSubview(button)
        return row
    }
}
