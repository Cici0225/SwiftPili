import UIKit

struct MomentParticipant: Hashable, Sendable {
    let mid: Int?
    let name: String?
    let face: String?

    var displayName: String { name ?? String(localized: "Unknown User") }

    @MainActor
    func profileAction(_ open: @escaping (Int, MomentParticipant) -> Void) -> UIAction? {
        guard let mid, mid > 0 else { return nil }
        return UIAction { _ in open(mid, self) }
    }
}

// These values are also the diffable content fingerprints. Keep actions out of equality.
struct MomentForwardRow: Identifiable, Hashable, Sendable {
    let id: String
    let user: MomentParticipant
    let pubTime: String
    private let text: [Piece]
    private let accentTheme: String?
    private let accentScope: AccentScope

    private struct Piece: Hashable, Sendable {
        let value: String
        let highlighted: Bool
    }

    @MainActor
    init(_ forward: DynamicForwardItem) {
        id = forward.idStr
        user = .init(mid: forward.user.numericMID, name: forward.user.name, face: forward.user.face)
        pubTime = forward.pubTime
        text = Self.pieces(rawText: forward.desc.text, nodes: forward.desc.richTextNodes)
        accentTheme = AccentStore.shared.theme?.rawValue
        accentScope = AccentStore.shared.scope
    }

    private static func pieces(rawText: String?, nodes: [DynamicRichContent.Node]?) -> [Piece] {
        let pieces = (nodes ?? []).compactMap { node -> Piece? in
            let value = DynamicRichContent.displayText(node)
            guard !value.isEmpty else { return nil }
            return Piece(value: value, highlighted: node.type == "RICH_TEXT_NODE_TYPE_AT"
                || node.type == "RICH_TEXT_NODE_TYPE_TOPIC" || value.hasPrefix("@"))
        }
        if !pieces.isEmpty { return pieces }
        guard let trimmed = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return [] }
        return [Piece(value: trimmed, highlighted: false)]
    }

    @MainActor
    static func formattedForwardText(
        rawText: String?,
        nodes: [DynamicRichContent.Node]?
    ) -> AttributedString? {
        formattedForwardText(pieces(rawText: rawText, nodes: nodes))
    }

    @MainActor
    private static func formattedForwardText(_ pieces: [Piece]) -> AttributedString? {
        guard !pieces.isEmpty else { return nil }
        var result = AttributedString()
        for piece in pieces {
            var run = AttributedString(piece.value)
            run.uiKit.foregroundColor = piece.highlighted ? UIColor.biliAccent : UIColor.label
            result.append(run)
        }
        return result
    }

    @MainActor
    func makeView(actions: MomentDetailCollectionActions) -> UIView {
        let avatar = MomentRowViews.avatar(user.face)
        let profile = user.profileAction(actions.onOpenParticipant)
        let avatarView = profile.map { MomentRowViews.button(avatar, label: user.displayName, action: $0) } ?? avatar
        let name = MomentRowViews.name(user, weight: .semibold)
        let header = UIStackView(arrangedSubviews: [name])
        // The disclosure image and flexible spacer have no shared text baseline.
        header.alignment = .center
        header.spacing = 6
        if !pubTime.isEmpty {
            let time = MomentRowViews.caption(pubTime, color: .tertiaryLabel)
            time.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            header.addArrangedSubview(time)
        }
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward", withConfiguration:
            UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        header.addArrangedSubview(UIView())
        header.addArrangedSubview(chevron)

        let body = UILabel()
        body.font = .preferredFont(forTextStyle: .subheadline)
        body.adjustsFontForContentSizeCategory = true
        body.numberOfLines = 4
        if let formatted = Self.formattedForwardText(text) {
            let attributed = NSMutableAttributedString(attributedString: NSAttributedString(formatted))
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2.5
            attributed.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: attributed.length))
            body.attributedText = attributed
        } else {
            body.text = String(localized: "Repost")
            body.textColor = .secondaryLabel
        }
        let content = UIStackView(arrangedSubviews: [header, body])
        content.axis = .vertical
        content.spacing = 5
        let label = [user.displayName, pubTime, body.text ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let post = MomentRowViews.button(content, label: label, action: UIAction { [open = actions.onOpenPost] _ in
            open(id)
        })
        post.accessibilityHint = String(localized: "Open reposted dynamic")
        return MomentRowViews.row([avatarView, post], alignment: .top)
    }
}

struct MomentReactionRow: Identifiable, Hashable, Sendable {
    let id: String
    let user: MomentParticipant
    let action: String?

    init(_ entry: MomentDetailViewModel.ReactionEntry) {
        id = entry.id
        user = .init(mid: entry.item.numericMID, name: entry.item.name, face: entry.item.face)
        action = entry.item.action
    }

    @MainActor
    func makeView(actions: MomentDetailCollectionActions) -> UIView {
        let row = MomentRowViews.row([
            MomentRowViews.avatar(user.face), MomentRowViews.name(user, weight: .medium), UIView(),
        ], alignment: .center)
        var label = user.displayName
        if let action, !action.isEmpty {
            let caption = MomentRowViews.caption(action, color: .secondaryLabel)
            let badge = UIStackView(arrangedSubviews: [caption])
            badge.isLayoutMarginsRelativeArrangement = true
            badge.directionalLayoutMargins = .init(top: 3, leading: 8, bottom: 3, trailing: 8)
            badge.backgroundColor = .tertiarySystemFill
            badge.layer.cornerRadius = ceil(caption.font.lineHeight / 2) + 3
            row.addArrangedSubview(badge)
            label += ", " + action
        }
        guard let profile = user.profileAction(actions.onOpenParticipant) else { return row }
        return MomentRowViews.button(row, label: label, action: profile)
    }
}

@MainActor
private enum MomentRowViews {
    static func row(_ views: [UIView], alignment: UIStackView.Alignment) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.alignment = alignment
        stack.spacing = 10
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 2, leading: 0, bottom: 2, trailing: 0)
        return stack
    }

    static func button(_ view: UIView, label: String, action: UIAction) -> UIView {
        let button = UIButton(type: .custom, primaryAction: action)
        button.accessibilityLabel = label
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            view.topAnchor.constraint(equalTo: button.topAnchor),
            view.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        return button
    }

    static func name(_ user: MomentParticipant, weight: UIFont.Weight) -> UILabel {
        let label = UILabel()
        label.text = user.displayName
        label.font = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: weight, traitCollection: label.traitCollection)
        label.adjustsFontForContentSizeCategory = true
        label.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)
        return label
    }

    static func caption(_ text: String, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textColor = color
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    static func avatar(_ face: String?) -> UIImageView {
        let view = UIImageView()
        view.layer.cornerRadius = 18
        view.tintColor = .tertiaryLabel
        view.widthAnchor.constraint(equalToConstant: 36).isActive = true
        view.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let request = UIKitCoverPipeline.avatarRequest(urlString: face, pointSize: 36, scale: max(1, view.traitCollection.displayScale))
        var active: UIKitCoverPipeline.CoverRequest?
        UIKitCoverPipeline.apply(to: view, request: request, activeRequest: &active,
                                 placeholderImage: UIImage(systemName: "person.crop.circle.fill"))
        return view
    }
}

@MainActor
enum MomentInteractionFeedback {
    static func state(_ feedback: MomentDetailSnapshotInput.StateFingerprint.Feedback, retry: @escaping () -> Void) -> UIView {
        switch feedback {
        case .loading:
            return loading(top: 60, bottom: 0)
        case .failure(let error):
            return unavailable(
                title: "Couldn't Load Moment", message: error, systemImage: "exclamationmark.triangle",
                padding: 24, bottom: 0, action: retry
            )
        }
    }

    static func banner() -> UIView {
        let icon = UIImageView(image: UIImage(systemName: "questionmark.bubble", withConfiguration:
            UIImage.SymbolConfiguration(textStyle: .footnote)))
        icon.tintColor = .secondaryLabel
        icon.adjustsImageSizeForAccessibilityContentSizeCategory = true
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let text = UILabel()
        text.text = String(localized: "Other interactions are not shown in this likes list.")
        text.font = .preferredFont(forTextStyle: .footnote)
        text.textColor = .secondaryLabel
        text.numberOfLines = 0
        text.adjustsFontForContentSizeCategory = true
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.spacing = 8
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = .init(top: 8, leading: 0, bottom: 8, trailing: 0)
        return row
    }

    static func loading(top: CGFloat = 16, bottom: CGFloat = 16) -> UIView {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return padded(spinner, top: top, bottom: bottom)
    }

    static func button(_ title: LocalizedStringResource, padding: CGFloat = 14, action: @escaping () -> Void) -> UIView {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.baseForegroundColor = .biliAccent
        let font = UIKitFeedFont.systemFont(textStyle: .footnote, weight: .medium, traitCollection: .current)
        config.attributedTitle = AttributedString(String(localized: title), attributes: AttributeContainer([.font: font]))
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        return padded(button, top: padding, bottom: padding)
    }

    static func failure(_ message: String, retry: @escaping () -> Void) -> UIView {
        unavailable(title: "Couldn't Load", message: message, systemImage: "exclamationmark.bubble",
                    padding: 8, smallButton: true, action: retry)
    }

    static func unavailable(
        title: LocalizedStringResource, message: String? = nil, systemImage: String,
        padding: CGFloat = 12, bottom: CGFloat? = nil, smallButton: Bool = false,
        actionTitle: LocalizedStringResource = "Retry", action: (() -> Void)? = nil
    ) -> UIView {
        var config = UIContentUnavailableConfiguration.empty()
        config.background = .clear()
        config.image = UIImage(systemName: systemImage)
        config.text = String(localized: title)
        config.textProperties.numberOfLines = 0
        config.secondaryText = message
        config.secondaryTextProperties.numberOfLines = 0
        if let action {
            config.button = .filled()
            config.button.cornerStyle = .capsule
            config.button.title = String(localized: actionTitle)
            config.button.baseBackgroundColor = .biliAccent
            if smallButton { config.button.buttonSize = .small }
            config.buttonProperties.primaryAction = UIAction { _ in action() }
        }
        return padded(UIContentUnavailableView(configuration: config), top: padding, bottom: bottom ?? padding, alignment: .fill)
    }

    private static func padded(_ view: UIView, top: CGFloat, bottom: CGFloat, alignment: UIStackView.Alignment = .center) -> UIView {
        let stack = UIStackView(arrangedSubviews: [view])
        stack.axis = .vertical
        stack.alignment = alignment
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: top, leading: 0, bottom: bottom, trailing: 0)
        return stack
    }
}
