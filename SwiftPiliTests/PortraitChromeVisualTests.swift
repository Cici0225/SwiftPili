import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PortraitChromeVisualTests {
    // Frame arithmetic and UIKit's Float-backed scale factor can round on readback.
    private let tolerance: CGFloat = 0.000001

    private func button(_ id: String, in view: UIView) throws -> UIButton {
        try #require(view.subviews.first { $0.accessibilityIdentifier == "player.portrait." + id } as? UIButton)
    }

    private func label(_ text: String, in view: UIView) throws -> UILabel {
        try #require(view.subviews.compactMap { $0 as? UILabel }.first { $0.text == text })
    }

    private func content() -> PortraitActionRailView.Content {
        let identity = PortraitActionRailView.Identity(
            owner: PlayerOwnerLease(owner: "visual", generation: 1), generation: 1, aid: 1, session: UUID()
        )
        var data = PortraitActionRailView.Content(identity: identity, commentsClosed: true, coins: 12345)
        data.onLike = {}
        data.onTriple = {}
        data.onCoin = {}
        data.onComments = {}
        data.onShare = {}
        return data
    }

    @Test func railFitsLastActionAndKeepsGapsTransparent() throws {
        let rail = PortraitActionRailView()
        rail.configure(content())
        rail.frame.size = rail.sizeThatFits(.zero)
        rail.layoutIfNeeded()
        let buttons = try ["like", "coin", "favorite", "comments", "share"].map { try button($0, in: rail) }
        #expect(rail.bounds.width == 48)
        #expect(buttons[0].frame.minY == 0)
        #expect(abs(buttons[4].frame.maxY - rail.bounds.height) < tolerance)
        for (previous, next) in zip(buttons, buttons.dropFirst()) {
            #expect(next.frame.height >= 44)
            let gap = next.frame.minY - previous.frame.maxY
            #expect(abs(gap - 13) < tolerance)
            #expect(rail.hitTest(CGPoint(x: 24, y: previous.frame.maxY + 6), with: nil) == nil)
        }
        #expect(rail.hitTest(buttons[4].center, with: nil) === buttons[4])
        let comments = buttons[3]
        comments.isHighlighted = true
        comments.isHighlighted = false
        #expect(abs(comments.alpha - 0.45) < 0.001)
        var open = content()
        open.commentsClosed = false
        rail.configure(open)
        #expect(comments.alpha == 1)
    }

    @Test func comboPreviewTintsOnlyTheSymbolAndPreservesCaptionMetrics() throws {
        let rail = PortraitActionRailView()
        let data = content()
        rail.configure(data)
        rail.frame.size = rail.sizeThatFits(.zero)
        rail.layoutIfNeeded()
        let likeButton = try button("like", in: rail)
        let like = try #require(likeButton as? TripleComboPillControl)
        let coin = try button("coin", in: rail)
        let favorite = try button("favorite", in: rail)
        let caption = try label(FormatUtils.viewCount(data.coins), in: coin)
        let symbol = try #require(coin.subviews.compactMap { $0 as? UIImageView }.first { $0.image != nil })
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: rail.traitCollection).pointSize
        let expected = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let stack = try #require(like.subviews.compactMap { $0 as? UIStackView }.first)
        let likeCaption = try #require(stack.arrangedSubviews.last as? UILabel)
        #expect(likeCaption.font == expected)
        #expect(caption.font == expected)
        #expect(caption.adjustsFontSizeToFitWidth)
        #expect(abs(caption.minimumScaleFactor - 0.8) < tolerance)
        #expect(abs(caption.frame.minY - symbol.frame.maxY - 4) < tolerance)
        #expect(symbol.layer.shadowOpacity == 0.5 && symbol.layer.shadowRadius == 3)
        #expect(caption.layer.shadowOpacity == 0.45 && caption.layer.shadowRadius == 2)
        #expect(symbol.tintColor == .white)
        #expect(!favorite.isEnabled)
        like.onHoldProgressChanged?(0.5)
        #expect(symbol.tintColor == UIColor.biliAccent)
        #expect(caption.font == expected)
        #expect(caption.textColor == UIColor.white.withAlphaComponent(0.92))
        #expect(!favorite.accessibilityTraits.contains(.selected))
        like.onHoldProgressChanged?(0.8)
        #expect(favorite.accessibilityTraits.contains(.selected))
        #expect(!favorite.isEnabled)
        like.onHoldProgressChanged?(0)
        #expect(symbol.tintColor == .white)
    }

    @Test func ownerFollowSlotAndTitleMatchOriginalSpacing() throws {
        let view = PortraitMetadataView()
        view.semanticContentAttribute = .forceLeftToRight
        let handle = "@" + String(repeating: "author", count: 8)
        let title = String(repeating: "Long title ", count: 20)
        var data = PortraitMetadataView.Content(owner: handle, title: title, reserveFollow: true)
        func render() {
            view.configure(data)
            view.frame.size = view.sizeThatFits(CGSize(width: 240, height: 500))
            view.layoutIfNeeded()
        }
        render()
        let owner = try button("owner", in: view)
        let follow = try button("follow", in: view)
        let titleButton = try button("title", in: view)
        let text = try label(title, in: titleButton)
        let name = try label(handle, in: owner)
        let reserved = owner.frame
        #expect(follow.isHidden)
        #expect(name.frame.minX == 35 && owner.frame.height == 28)
        #expect(titleButton.frame.minY - owner.frame.maxY == 8)
        #expect(view.bounds.height - titleButton.frame.maxY == 32)
        #expect(text.numberOfLines == 2 && text.textAlignment == .left)
        #expect(text.textColor == UIColor.white.withAlphaComponent(0.95))
        #expect(text.layer.shadowOpacity == 0.45 && text.layer.shadowRadius == 2)
        data.reserveFollow = false
        data.showFollow = true
        data.expanded = true
        render()
        #expect(owner.frame == reserved)
        #expect(!follow.isHidden && !follow.isEnabled)
        #expect(follow.frame.minX - owner.frame.maxX == 8)
        #expect(follow.layer.cornerRadius == follow.bounds.height / 2)
        #expect(follow.titleColor(for: .disabled) == .white)
        #expect(text.numberOfLines == 4)
        data.onFollow = {}
        data.onDetails = {}
        view.semanticContentAttribute = .forceRightToLeft
        render()
        #expect(follow.isEnabled && follow.alpha == 1)
        #expect(owner.frame.minX - follow.frame.maxX == 8)
        #expect(text.numberOfLines == 2 && text.textAlignment == .right)
    }

    @Test func summaryRestoresPlainStatsAfterEpisodeAndDetailsCapsules() throws {
        let view = PortraitMetadataView()
        view.semanticContentAttribute = .forceLeftToRight
        var data = PortraitMetadataView.Content(badge: "2/12")
        func render(_ width: CGFloat = 300) {
            view.configure(data)
            view.frame.size = view.sizeThatFits(CGSize(width: width, height: 200))
            view.layoutIfNeeded()
        }
        render()
        let summary = try button("episodesBadge", in: view)
        let number = try label("2/12", in: summary)
        let episodes = try label(String(localized: "Episodes"), in: summary)
        #expect(summary.bounds.height == 24 && summary.layer.borderWidth == 0.5)
        #expect(abs(episodes.frame.minX - number.frame.maxX - 4) < tolerance)
        #expect(number.textColor == UIColor.white.withAlphaComponent(0.92))
        data.description = "Preview"
        data.onDetails = {}
        render()
        let entry = try button("descriptionEntry", in: view)
        let badge = try label("2/12", in: entry)
        let preview = try label("Preview", in: entry)
        let details = try label(String(localized: "Details"), in: entry)
        #expect(entry.isUserInteractionEnabled)
        #expect(abs(preview.frame.minX - badge.frame.maxX - 13) < tolerance)
        #expect(abs(details.frame.minX - preview.frame.maxX - 6) < tolerance)
        #expect(preview.layer.shadowOpacity == 0)
        #expect(preview.textColor == UIColor.white.withAlphaComponent(0.84))
        render(88)
        #expect(entry.frame.width <= 88 + tolerance)
        #expect(preview.frame.maxX <= details.frame.minX + tolerance)
        data = .init(stats: "42 views")
        render()
        let plain = try button("descriptionEntry", in: view)
        let stats = try label("42 views", in: plain)
        #expect(stats.font == UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: view.traitCollection))
        #expect(stats.frame.minX == 0 && plain.layer.borderWidth == 0)
        #expect(stats.layer.shadowOpacity == 0.45)
        #expect(!plain.isUserInteractionEnabled)
        #expect(plain.accessibilityLabel == "42 views")
        #expect(plain.subviews.compactMap { $0 as? UIImageView }.allSatisfy { $0.isHidden || $0.image == nil })
    }
}
