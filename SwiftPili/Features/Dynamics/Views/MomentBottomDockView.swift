import Observation
import UIKit

@MainActor
final class MomentDockMount {
    private var configuration: MomentDockConfiguration?
    private var source: CommentComposerUploadOwner.SourceIdentity?
    private var style = UIUserInterfaceStyle.unspecified
    private(set) var dock: MomentBottomDockView?

    func update(_ next: MomentDockConfiguration?, in parent: UIView, style: UIUserInterfaceStyle) {
        guard let next, next.state.commentSessionGeneration == AuthManager.shared.sessionGeneration else {
            tearDown()
            return
        }
        let identity = next.viewModel.commentComposerContext.sourceIdentity
        if source != identity || configuration?.state !== next.state || configuration?.dynamicId != next.dynamicId
            || configuration?.viewModel !== next.viewModel {
            tearDown()
        }
        self.style = style
        source = identity
        configuration = next
        if let dock {
            next.render(in: dock, style: style)
        } else {
            let dock = MomentBottomDockView(frame: parent.bounds)
            self.dock = dock
            parent.addSubview(dock)
            observe()
        }
    }

    private func observe() {
        guard let configuration, let dock, let parent = dock.superview else { return }
        let valid = withObservationTracking {
            guard configuration.state.commentSessionGeneration == AuthManager.shared.sessionGeneration,
                  source == configuration.viewModel.commentComposerContext.sourceIdentity else { return false }
            configuration.render(in: dock, style: style)
            return true
        } onChange: { [weak self, weak dock] in
            Task { @MainActor in
                guard let self, let dock, self.dock === dock else { return }
                self.observe()
            }
        }
        if !valid { update(configuration, in: parent, style: style) }
    }

    func layout(in bounds: CGRect, bottomInset: CGFloat = 0) {
        dock?.frame = bounds
        dock?.bottomInset = bottomInset
    }

    func tearDown() {
        dock?.tearDown()
        dock?.removeFromSuperview()
        dock = nil
        configuration = nil
        source = nil
    }
}

@MainActor
struct MomentDockPrompt {
    let text: String
    let enabled: Bool
    let showsDraft: Bool

    init(loggedIn: Bool, canComment: Bool, draft: String, hasPictures: Bool, replyName: String?) {
        enabled = !loggedIn || canComment
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        showsDraft = loggedIn && canComment && (!trimmed.isEmpty || hasPictures || replyName != nil)
        if !loggedIn { text = String(localized: "Sign in to comment...") }
        else if !canComment { text = String(localized: "Comments are turned off") }
        else if !trimmed.isEmpty { text = trimmed }
        else if hasPictures { text = String(localized: "[Image draft]") }
        else if let replyName { text = CommentComposerBar.replyPlaceholder(to: replyName) }
        else { text = String(localized: "Write a comment...") }
    }
}

@MainActor
final class MomentBottomDockView: UIView {
    struct Content {
        let prompt: MomentDockPrompt
        let forwards: Int
        let likes: Int
        let liked: Bool
        let onInput: () -> Void
        let onRepost: () -> Void
        let onLike: () -> Void
    }

    static func height(for category: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        return max(38, ceil(font.lineHeight) + 8) + 17
    }

    private let bar = UIView()
    private let divider = UIView()
    private let scrim = UIControl()
    let input = UIButton(type: .custom)
    let repost = UIButton(type: .custom)
    let like = UIButton(type: .custom)
    let panel = CommentComposerPanelView()
    private let anchor = CommentKeyboardAccessoryPresenter.AnchorView(dockSlot: CommentComposerDockSlot())
    private var content: Content?
    private var expanded = false
    var bottomInset: CGFloat = 0 {
        didSet { if oldValue != bottomInset { setNeedsLayout() } }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) && (expanded || point.y >= bar.frame.minY)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.06)
        scrim.alpha = 0
        scrim.addAction(UIAction { [weak self] _ in self?.panel.requestCollapseFromOverlay() }, for: .touchUpInside)
        addSubview(scrim)
        addSubview(bar)
        bar.backgroundColor = .systemBackground
        divider.backgroundColor = .separator
        divider.alpha = 0.32
        bar.addSubview(divider)
        for button in [input, repost, like] { bar.addSubview(button) }
        input.contentHorizontalAlignment = .leading
        input.addAction(UIAction { [weak self] _ in self?.content?.onInput() }, for: .touchUpInside)
        repost.addAction(UIAction { [weak self] _ in self?.content?.onRepost() }, for: .touchUpInside)
        like.addAction(UIAction { [weak self] _ in self?.content?.onLike() }, for: .touchUpInside)
        repost.accessibilityLabel = String(localized: "Repost")
        like.accessibilityLabel = String(localized: "Like")
        anchor.isUserInteractionEnabled = false
        anchor.accessibilityElementsHidden = true
        addSubview(anchor)
        panel.dockSlot = anchor.dockSlot
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLayoutDirection.self]) {
            (view: MomentBottomDockView, _: UITraitCollection) in view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ next: Content, composer: CommentComposerPanelConfiguration, expanded: Bool,
               style: UIUserInterfaceStyle, reduceMotion: Bool) {
        let animate = window != nil && !reduceMotion
        let bounce = animate && content != nil && content?.liked != next.liked && !expanded
        content = next
        panel.apply(composer)
        anchor.dockSlot.attach(panel)
        anchor.preferredInterfaceStyle = style
        let changed = self.expanded != expanded
        self.expanded = expanded
        bar.isUserInteractionEnabled = !expanded
        bar.accessibilityElementsHidden = expanded
        scrim.isUserInteractionEnabled = expanded
        setNeedsLayout()
        layoutIfNeeded()
        anchor.update(isPresented: expanded, maxWidth: ReadableWidth.feed)
        if bounce { like.imageView?.addSymbolEffect(.bounce) }
        let update = {
            self.scrim.alpha = expanded ? 1 : 0
            self.bar.alpha = expanded ? 0 : 1
            self.bar.transform = expanded && !reduceMotion
                ? CGAffineTransform(translationX: 0, y: self.bar.bounds.height) : .identity
        }
        if changed && animate {
            UIView.animate(withDuration: 0.32, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: update)
        } else { update() }
    }

    func tearDown() {
        content = nil
        panel.tearDown()
        anchor.tearDown()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let content else { return }
        scrim.frame = bounds
        let span = min(bounds.width, ReadableWidth.feed)
        anchor.frame = CGRect(x: bounds.midX - span / 2, y: 0, width: span, height: bounds.height)
        let height = Self.height(for: traitCollection.preferredContentSizeCategory)
        bar.bounds.size = CGSize(width: bounds.width, height: height + bottomInset)
        bar.center = CGPoint(x: bounds.midX, y: bounds.maxY - bar.bounds.height / 2)
        divider.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1 / max(1, traitCollection.displayScale))
        let width = min(max(0, bounds.width - 32), ReadableWidth.feed)
        let left = (bounds.width - width) / 2
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        func frame(_ offset: CGFloat, _ length: CGFloat) -> CGRect {
            CGRect(x: left + (rtl ? width - offset - length : offset), y: 9, width: length, height: height - 17)
        }
        configureInput(content.prompt)
        let font = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traitCollection)
        let digits = UIFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .medium)
        let repostText = content.forwards > 0 ? FormatUtils.viewCount(content.forwards) : nil
        let likeText = content.likes > 0 ? FormatUtils.viewCount(content.likes) : nil
        func actionWidth(_ title: String?) -> CGFloat {
            guard let title else { return 44 }
            return 45 + ceil((title as NSString).size(withAttributes: [.font: digits]).width)
        }
        // Preserve the prompt and both actions on narrow columns. VoiceOver still reads the counts.
        let compact = actionWidth(repostText) + actionWidth(likeText) + 14 + 108 > width
        let repostWidth = compact ? 44 : actionWidth(repostText)
        let likeWidth = compact ? 44 : actionWidth(likeText)
        let inputWidth = max(0, width - repostWidth - likeWidth - 14)
        input.frame = frame(0, inputWidth)
        repost.frame = frame(inputWidth + 10, repostWidth)
        like.frame = frame(inputWidth + 14 + repostWidth, likeWidth)
        configureAction(repost, icon: "arrow.2.squarepath", title: repostText, active: false, compact: compact, font: digits)
        configureAction(like, icon: content.liked ? "heart.fill" : "heart", title: likeText,
                        active: content.liked, compact: compact, font: digits)
    }

    private func configureInput(_ prompt: MomentDockPrompt) {
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        let color: UIColor = prompt.enabled ? .secondaryLabel : .tertiaryLabel
        var config = UIButton.Configuration.plain()
        config.background.backgroundColor = UIColor { traits in
            let fill = UIColor.secondarySystemFill.resolvedColor(with: traits)
            return fill.withAlphaComponent(fill.cgColor.alpha * 0.68)
        }
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 0, leading: 14, bottom: 0, trailing: 14)
        config.titleLineBreakMode = .byTruncatingTail
        config.attributedTitle = AttributedString(prompt.text, attributes: AttributeContainer()
            .font(font).foregroundColor(prompt.showsDraft ? UIColor.label : color))
        config.imagePadding = 8
        let icon = prompt.showsDraft ? "circle.fill" : (prompt.enabled ? "bubble.left" : "exclamationmark.bubble")
        let size = prompt.showsDraft ? 7 : min(font.pointSize, 22)
        config.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: size))?
            .withTintColor(prompt.showsDraft ? .biliAccent : color, renderingMode: .alwaysOriginal)
        input.configuration = config
        input.isEnabled = prompt.enabled
        input.accessibilityLabel = prompt.text
    }

    private func configureAction(_ button: UIButton, icon: String, title: String?, active: Bool,
                                 compact: Bool, font: UIFont) {
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.baseForegroundColor = active ? .biliAccent : UIColor.label.withAlphaComponent(0.82)
        config.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        if !compact, let title {
            config.imagePadding = 5
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer().font(font))
        }
        button.configuration = config
        button.accessibilityValue = title
        button.accessibilityTraits = active ? [.button, .selected] : .button
    }
}
