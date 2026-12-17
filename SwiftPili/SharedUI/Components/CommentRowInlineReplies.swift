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
    private static var cachedInlineImage: (key: String, image: UIImage)?

    static var inlineImage: UIImage {
        let store = AccentStore.shared
        let cacheKey = "\(store.theme?.rawValue ?? "default"):\(store.scope.rawValue)"
        let image: UIImage
        if let cached = cachedInlineImage, cached.key == cacheKey {
            image = cached.image
        } else {
            let rendered = renderInlinePill(fill: .biliAccent)
            cachedInlineImage = (cacheKey, rendered)
            image = rendered
        }
        return image
    }

    private static func renderInlinePill(fill: UIColor) -> UIImage {
        let baseFont = UIFont.systemFont(ofSize: 8.5, weight: .heavy)
        let font: UIFont = if let desc = baseFont.fontDescriptor.withDesign(.rounded) {
            UIFont(descriptor: desc, size: 8.5)
        } else {
            baseFont
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let label = "UP" as NSString
        let textSize = label.size(withAttributes: attrs)
        let size = CGSize(width: ceil(textSize.width) + 7, height: ceil(textSize.height) + 2)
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
