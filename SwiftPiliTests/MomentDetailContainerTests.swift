import Foundation
import SwiftUI
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Moment detail container")
struct MomentDetailContainerTests {
    private typealias Section = MomentDetailView.InteractionSection
    private typealias Item = DynamicFeedResult.DynamicItem
    private typealias Input = MomentDetailSnapshotInput

    @Test("Panel tracks the former split layout and mirrors without changing readable width")
    func layout() {
        typealias Original = DetailCompanionSplitLayout<EmptyView, EmptyView>
        for width: CGFloat in [900, 1100, 1366] {
            let bounds = CGRect(x: 8, y: 12, width: width, height: 740)
            let ltr = MomentDetailSplitLayout(bounds: bounds, showsPanel: true, rightToLeft: false)
            let rtl = MomentDetailSplitLayout(bounds: bounds, showsPanel: true, rightToLeft: true)
            #expect(ltr.panel.width == Original.companionWidth(containerWidth: width))
            #expect(ltr.panel.minY == bounds.minY + 16)
            #expect(ltr.panel.maxY == bounds.maxY - 24)
            #expect(ltr.panel.maxX == bounds.maxX - 24)
            #expect(ltr.primary.maxX == ltr.panel.minX)
            #expect(rtl.primary.minX == rtl.panel.maxX)
            #expect(rtl.panel.minX == bounds.minX + 24)
            #expect(rtl.primary.size == ltr.primary.size)
            let readable = min(ReadableWidth.feed, ltr.primary.width - 2 * MomentDetailSplitLayout.primaryInset)
            #expect(readable == Original.primaryContentWidth(containerWidth: width))
        }
    }

    @Test("Only the native card occupies the primary column; the fixed header sits outside the feed")
    func childContainment() throws {
        let controller = MomentDetailSplitController()
        let single = MomentDetailCollectionViewController()
        defer { controller.tearDown(); single.tearDown() }
        controller.view.frame = CGRect(x: 0, y: 0, width: 1100, height: 800)
        let loading = content(item: nil)
        controller.apply(loading, environment: .init(), feedEnvironment: .init())
        controller.view.layoutIfNeeded()
        let panel = try #require(controller.header.superview)
        #expect(panel.isHidden)
        #expect(controller.primary.view.frame == controller.view.bounds)

        let loaded = content(item: try item(), skeletons: 6)
        controller.apply(loaded, environment: .init(), feedEnvironment: .init())
        controller.view.layoutIfNeeded()
        #expect(controller.primary.parent === controller)
        #expect(controller.feed.parent === controller)
        #expect(!panel.isHidden)
        #expect(panel.frame.width == 374)
        #expect(controller.primary.view.frame.maxX == panel.frame.minX)
        #expect(controller.feed.view.superview === panel)
        #expect(controller.feed.view.frame.minY == controller.header.frame.maxY)
        #expect(controller.feed.view.frame.maxY == panel.bounds.maxY)
        #expect(controller.feed.config.skeletonCount == 6)
        #expect(controller.feed.config.keyboardDismissMode == .interactive)
        #expect(controller.feed.config.bottomClearance == 76)
        #expect(controller.feed.config.onRefresh != nil)
        let primaryList = try #require(controller.primary.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(primaryList.refreshControl == nil)
        #expect(primaryList.keyboardDismissMode == .interactive)
        single.view.frame = controller.view.bounds
        single.apply(view: loaded, hostEnvironment: .init(), externalBottomSafeAreaInset: 34)
        single.view.layoutIfNeeded()
        let singleList = try #require(single.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(singleList.refreshControl != nil)
        #expect(singleList.keyboardDismissMode == .onDrag)
        #expect(singleList.numberOfSections == 2)
        #expect(primaryList.numberOfSections == 1)

        controller.apply(loading, environment: .init(), feedEnvironment: .init())
        controller.view.layoutIfNeeded()
        #expect(panel.isHidden)
        #expect(controller.feed.config.skeletonCount == 0)
        #expect(controller.primary.view.frame == controller.view.bounds)
    }

    @Test("Single and split pages mount one dock, replace callbacks, and release old composers")
    func dockOwnership() throws {
        let single = MomentDetailCollectionViewController()
        let split = MomentDetailSplitController()
        let model = MomentDetailViewModel(initialDynamicId: "parent")
        let state = MomentCommentComposerState()
        var calls: [String] = []
        func config(_ draft: MomentCommentComposerState, _ name: String) -> MomentDockConfiguration {
            .init(viewModel: model, dynamicId: "parent", state: draft, onRepost: {},
                  onLike: { calls.append(name) }, onRequireLogin: {}, reduceMotion: true, reduceTransparency: false)
        }
        var loaded = content(item: try item())
        loaded.dock = config(state, "old")
        single.apply(view: loaded, hostEnvironment: .init(), externalBottomSafeAreaInset: 34)
        let dock = try #require(single.view.subviews.compactMap { $0 as? MomentBottomDockView }.first)
        let slot = try #require(dock.panel.dockSlot)
        #expect(dock.bottomInset >= 34)
        loaded.dock = config(state, "new")
        single.apply(view: loaded, hostEnvironment: .init(), externalBottomSafeAreaInset: 0)
        #expect(single.view.subviews.last === dock)
        #expect(slot.panel === dock.panel)
        dock.like.sendActions(for: .touchUpInside)
        #expect(calls == ["new"])
        loaded.dock = config(MomentCommentComposerState(), "replacement")
        single.apply(view: loaded, hostEnvironment: .init(), externalBottomSafeAreaInset: 0)
        #expect(dock.superview == nil && slot.panel == nil)
        let replacement = try #require(single.view.subviews.last as? MomentBottomDockView)
        single.tearDown()
        #expect(replacement.superview == nil)
        split.apply(loaded, environment: .init(), feedEnvironment: .init())
        let panel = try #require(split.header.superview)
        let companion = try #require(panel.subviews.last as? MomentBottomDockView)
        #expect(!split.primary.view.subviews.contains { $0 is MomentBottomDockView })
        split.apply(content(item: nil), environment: .init(), feedEnvironment: .init())
        #expect(companion.superview == nil)
        split.tearDown()
    }

    @Test("Fixed tabs replace stale actions and expose the three sections as an accessibility menu")
    func headerActions() throws {
        let header = MomentDetailStickyHeaderView(companionWidth: 360)
        func descendants(_ view: UIView) -> [UIView] {
            view.subviews + view.subviews.flatMap { descendants($0) }
        }
        var selected: [Section] = []
        func configure(_ section: Section, source: Bool = true, accessible: Bool = false) {
            header.configure(fingerprint: fingerprint(section, source: source, accessible: accessible),
                             horizontalInset: 20, onSelectSection: { selected.append($0) }, onSelectCommentSort: { _ in })
        }
        header.configure(fingerprint: fingerprint(.comments), horizontalInset: 20,
                         onSelectSection: { _ in Issue.record("Used the old callback") }, onSelectCommentSort: { _ in })
        configure(.comments)
        let views = descendants(header)
        let sort = try #require(views.compactMap { $0 as? CommentSortControl }.first)
        #expect(!sort.isHidden)
        let reposts = try #require(views.compactMap { $0 as? UIControl }.first {
            $0.accessibilityLabel == String(localized: "Reposts")
        })
        reposts.sendActions(for: .touchUpInside)
        configure(.forwards)
        reposts.sendActions(for: .touchUpInside)
        #expect(selected == [.forwards])
        #expect(sort.isHidden)
        configure(.comments, source: false)
        #expect(sort.isHidden)
        configure(.likes, accessible: true)
        let menu = try #require(views.compactMap { $0 as? UIButton }.first {
            $0.accessibilityLabel == String(localized: "Moment Interactions")
        })
        #expect(!menu.isHidden)
        #expect(menu.menu?.children.count == 3)
        #expect(header.companionHeight >= 60)
    }

    @Test("Each tab pages its own data; replacement comments refresh their native row callbacks")
    func companionItems() throws {
        let post = try item()
        var pages: [Section] = []
        for section in Section.allCases {
            let config = content(item: post, section: section, page: { pages.append($0) }).companionConfiguration()
            config.onWillDisplayItemAt?(0)
            if section == .likes {
                #expect(config.items.first?.id == AnyHashableSendable("reaction-banner"))
            }
        }
        #expect(pages == Section.allCases)
        let comment = try JSONDecoder().decode(CommentResult.CommentItem.self, from: Data("""
        {"rpid":777,"oid":123,"mid":8888,"rcount":5,"count":5,"like":10,"ctime":1700000000,
         "member":{"mid":"8888","uname":"tester","avatar":""},"content":{"message":"hello"}}
        """.utf8))
        let first = content(item: post, comments: [comment]).companionConfiguration()
        let replaced = content(item: post, comments: [comment]).companionConfiguration()
        let row = try #require(first.items.first)
        #expect(row.id == AnyHashableSendable(777))
        #expect(replaced.items.first?.needsUpdate(from: row) == true)
        guard case .row(let makeRow) = row.content else {
            Issue.record("Expected native comment row")
            return
        }
        #expect(makeRow().comment.rpid == 777)
    }

    @Test("Replacing a seed with the same ID detects text, author, same-count media and quoted post changes")
    func cardContent() throws {
        let initial = Input.CardContent(try item())
        let unchanged = Input.CardContent(try item())
        #expect(initial == unchanged)
        for replacement in try [item(text: "new"), item(face: "other"), item(image: "two"), item(quote: "edited")] {
            #expect(replacement.id == "parent")
            #expect(initial != Input.CardContent(replacement))
        }
    }

    @Test func commentAnchorMovesAcrossPinnedAndSplitHeaders() throws {
        let single = MomentDetailCollectionViewController()
        let split = MomentDetailSplitController()
        defer { single.tearDown(); split.tearDown() }
        let comments = try (1...40).map { id in
            try JSONDecoder().decode(CommentResult.CommentItem.self, from: Data("""
            {"rpid":\(id),"oid":123,"mid":8888,"rcount":0,"count":0,"like":0,"ctime":1700000000,
             "member":{"mid":"8888","uname":"tester","avatar":""},"content":{"message":"Comment \(id)"}}
            """.utf8))
        }
        let loaded = content(item: try item(), comments: comments)
        single.view.frame = CGRect(x: 0, y: 0, width: 430, height: 650)
        single.apply(view: loaded, hostEnvironment: .init(), externalBottomSafeAreaInset: 0)
        single.view.layoutIfNeeded()
        split.view.frame = CGRect(x: 0, y: 0, width: 1050, height: 700)
        split.apply(loaded, environment: .init(), feedEnvironment: .init())
        split.view.layoutIfNeeded()
        let key = CommentFeedCellKey.item(.init(15))
        single.restoreDetailAnchor(.init(key: key, fraction: 0.25))
        let inline = try #require(single.captureDetailAnchor())
        #expect(inline.key == key)
        split.feed.restoreDetailAnchor(inline)
        #expect(split.feed.captureDetailAnchor()?.key == key)
    }

    @Test("A late article ID refreshes the link even when the displayed article is unchanged")
    func articleTarget() throws {
        func post(_ target: String) throws -> Item {
            try JSONDecoder().decode(Item.self, from: Data("""
            {"id_str":"parent","basic":{"comment_type":12,"comment_id_str":"\(target)"},
             "modules":{"module_dynamic":{"major":{"article":{"title":"Article"}}}}}
            """.utf8))
        }
        let seed = try post("")
        let fetched = try post("123")
        let corrected = try post("456")
        #expect(seed.articleCvid == nil)
        #expect(fetched.articleCvid == 123)
        #expect(Input.CardContent(seed) != Input.CardContent(fetched))
        #expect(Input.CardContent(fetched) != Input.CardContent(corrected))
    }

    private func item(text: String = "hello", face: String = "", image: String = "one", quote: String = "orig") throws -> Item {
        try JSONDecoder().decode(Item.self, from: Data("""
        {"id_str":"parent","modules":{"module_author":{"name":"A","mid":1,"face":"\(face)"},
         "module_dynamic":{"desc":{"text":"\(text)"},"major":{"draw":{"items":[{"src":"\(image)","width":40,"height":40}]}}}},
         "orig":{"id_str":"source","modules":{"module_dynamic":{"desc":{"text":"\(quote)"}}}}}
        """.utf8))
    }

    private func fingerprint(_ section: Section, source: Bool = true, accessible: Bool = false) -> Input.HeaderFingerprint {
        .init(section: section, commentSort: .top, hasCommentSource: source, commentTotal: 0,
              forwardCount: 0, likeCount: 0, isAccessibilitySize: accessible)
    }

    private func content(item: Item?, section: Section = .comments, comments: [CommentResult.CommentItem] = [],
                         skeletons: Int = 0, page: @escaping (Section) -> Void = { _ in }) -> MomentDetailCollectionView {
        let input = Input(
            dynamicID: "parent", commentContext: .init(author: 1, lineage: UUID(),
                source: .init(owner: UUID(), sourceRevision: 1), isReady: true),
            section: section, stateFingerprint: .init(isLoading: item == nil, error: nil),
            cardFingerprint: item.map {
                .init(id: $0.id, content: .init($0), liked: false, likeCount: 0, commentCount: 0, forwardCount: 0,
                      isFollowingAuthor: nil, isTogglingFollow: false, polls: [])
            }, headerFingerprint: fingerprint(section), commentFingerprints: comments.map { .init($0) },
            forwardRows: [], reactionRows: [], footerFingerprint: nil, showsReactionBanner: section == .likes,
            skeletonCount: skeletons, composerClearance: item == nil ? 0 : 72
        )
        let actions = MomentDetailCollectionActions(
            onRefresh: { false }, onLoadMoreComments: { page(.comments) }, onLoadMoreForwards: { page(.forwards) },
            onLoadMoreReactions: { page(.likes) }, onOpenPost: { _ in }, onOpenProfile: { _ in }, onOpenVideo: { _ in },
            onOpenArticle: { _ in }, onOpenLiveRoom: { _ in }, onImageTap: { _ in }, onToggleFollow: {},
            onScrolledPastAuthorChanged: { _ in }, onSelectSection: { _ in }, onSelectCommentSort: { _ in },
            onRetryMoment: {}, onOpenParticipant: { _, _ in }, makeCommentRow: { CommentRowView(comment: $0) },
            makeFooterView: { _ in UIView() }
        )
        return MomentDetailCollectionView(input: input, item: item, comments: comments, liked: false, likeCount: 0,
                                          followState: nil, actions: actions)
    }
}
