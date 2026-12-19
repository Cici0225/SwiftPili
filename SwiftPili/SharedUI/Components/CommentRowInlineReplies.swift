import UIKit

enum CommentInlineRepliesSection {
    @MainActor
    static func replyPreviews(
        for comment: CommentResult.CommentItem,
        upMid: Int?,
        revisionFor: ((Int) -> CommentAIFilterEngine.ReplyRevision?)? = nil
    ) -> ArraySlice<CommentResult.CommentItem> {
        let replies = comment.replies ?? []
        let engine = CommentAIFilterEngine.shared
        let filterStore = LocalContentFilterStore.shared
        let hideAI = engine.isEnabled && engine.config.mode == .hideCompletely
        var visible: [CommentResult.CommentItem] = []
        visible.reserveCapacity(min(3, replies.count))
        for sub in replies {
            if filterStore.shouldHideCommentCompletely(mid: sub.mid, content: sub.content.displayMessage) {
                continue
            }
            if hideAI, engine.shouldHide(sub, upMid: upMid, revision: revisionFor?(sub.rpid)) {
                continue
            }
            visible.append(sub)
            if visible.count == 3 { break }
        }
        return visible[...]
    }
}

@MainActor
enum UPBadge {
    static let title = "UP"
    private static var cachedInlineImage: (font: UIFont, fill: UIColor, image: UIImage)?

    static func font(traits: UITraitCollection, compact: Bool) -> UIFont {
        let style: MediaBadgeStyle = compact ? .compact : .standard
        let base = style.font(traits: traits, weight: .heavy)
        guard let rounded = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: rounded, size: base.pointSize)
    }

    static func inlineImage(traits: UITraitCollection) -> UIImage {
        let font = font(traits: traits, compact: true)
        let fill = UIColor.biliAccent.resolvedColor(with: traits)
        if let cachedInlineImage, cachedInlineImage.font == font, cachedInlineImage.fill == fill {
            return cachedInlineImage.image
        }
        let image = renderInlinePill(font: font, fill: fill)
        cachedInlineImage = (font, fill, image)
        return image
    }

    private static func renderInlinePill(font: UIFont, fill: UIColor) -> UIImage {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let label = title as NSString
        let textSize = label.size(withAttributes: attrs)
        let style = MediaBadgeStyle.compact
        let size = CGSize(width: ceil(textSize.width) + 2 * style.horizontal,
                          height: ceil(textSize.height) + 2 * style.vertical)
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            fill.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: AppRadius.badge).fill()
            let textOrigin = CGPoint(
                x: (size.width - textSize.width) * 0.5,
                y: (size.height - textSize.height) * 0.5
            )
            label.draw(at: textOrigin, withAttributes: attrs)
        }
    }
}
