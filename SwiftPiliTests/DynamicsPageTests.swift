import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct DynamicsPageTests {
    @Test func compactWaterfallPreservesOriginalDensity() {
        let columns = DynamicsWaterfallCollectionLayout.columns(width: 358, division: nil, accessibility: false)
        #expect(columns.origins == [10, 183])
        #expect(columns.width == 165)
        #expect(DynamicsWaterfallCollectionLayout.rowSpacing == 8)
    }

    @Test func partialWindowUsesWiderPaneOnly() {
        for x in [76, 420] {
            let fold = CGRect(x: CGFloat(x), y: 0, width: 24, height: 640)
            for accessibility in [false, true] {
                let columns = DynamicsWaterfallCollectionLayout.columns(width: 520, division: fold, accessibility: accessibility)
                #expect(columns.origins.count == (accessibility ? 1 : 2))
                for origin in columns.origins {
                    #expect(origin >= 10 && origin + columns.width <= 510)
                    #expect(origin + columns.width <= fold.minX || origin >= fold.maxX)
                }
            }
        }
    }

    @Test func waterfallKeepsCardsOnEitherSideOfDivision() {
        let fold = CGRect(x: 438, y: 0, width: 24, height: 680)
        for accessibility in [false, true] {
            let columns = DynamicsWaterfallCollectionLayout.columns(width: 920, division: fold, accessibility: accessibility)
            #expect(columns.origins.count == (accessibility ? 2 : 4))
            for x in columns.origins {
                #expect(x + columns.width <= fold.minX || x >= fold.maxX)
                #expect(x >= 12 && x + columns.width <= 908)
            }
        }
    }

    private let first = RelationTag(tagid: 1, name: String(repeating: "Group", count: 16), count: 10)
    private let second = RelationTag(tagid: 2, name: "Other", count: 1)

    private func render(_ page: DynamicsPageController, _ tab: DynamicsPrimaryTab, compact: Bool = true) {
        page.render(.init(
            activeTab: tab, showsCompose: compact, tags: tab == .all ? [first, second] : [],
            selectedTag: first, loading: false, onSelectTab: { _ in }, onSelectGroup: { _ in }, onCompose: {}
        ), accent: .systemPink, reduceTransparency: true)
        page.view.layoutIfNeeded()
    }

    @Test func navigationComposeFollowsWidthAndAccount() throws {
        let owner = UIViewController()
        let nav = UINavigationController(rootViewController: owner)
        nav.loadViewIfNeeded()
        let page = DynamicsPageController()
        owner.addChild(page)
        owner.view.addSubview(page.view)
        page.didMove(toParent: owner)
        let model = DynamicsViewModel()
        let picker = DynamicsFollowingPickerState(recent: .init(), following: .init(), selectedMID: nil)
        let session = DynamicsPageAccount(loggedIn: true, generation: UUID(), revision: 1)
        page.updateAccount(session, model: model, picker: picker)
        render(page, .all, compact: false)
        let button = try #require(owner.navigationItem.rightBarButtonItem)
        #expect(page.navigationItem.rightBarButtonItem == nil)
        render(page, .all)
        #expect(owner.navigationItem.rightBarButtonItem == nil)
        render(page, .article, compact: false)
        #expect(owner.navigationItem.rightBarButtonItem === button)
        page.updateAccount(.init(loggedIn: false, generation: UUID(), revision: 2), model: model, picker: picker)
        render(page, .article, compact: false)
        #expect(owner.navigationItem.rightBarButtonItem == nil)
        page.updateAccount(session, model: model, picker: picker)
        render(page, .all, compact: false)
        let unrelated = UIBarButtonItem()
        owner.navigationItem.rightBarButtonItem = unrelated
        page.tearDown()
        #expect(owner.navigationItem.rightBarButtonItem === unrelated)
    }

    @Test func switchingRetainsScrollAndRestrictsInteraction() throws {
        let page = DynamicsPageController()
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        page.applyHostEnvironment(.init(isTabSelected: true, scrollToTopTick: 2))
        render(page, .all)
        let all = try #require(page.activeFeed)
        #expect(page.children.count == 1)
        let items = try (1...30).map { id in
            try JSONDecoder().decode(DynamicFeedResult.DynamicItem.self, from: Data("""
            {"id_str":"\(id)","modules":{"module_author":{"mid":1,"name":"A"},
            "module_dynamic":{"desc":{"text":"Post \(id)"}}}}
            """.utf8))
        }
        all.update(
            snapshot: .init(items: items, fingerprints: items.map(DynamicsItemFingerprint.init), itemsRevision: 1,
                            peopleHeader: nil, feedback: .none, showsPaginationSpinner: false, placeholderCount: 0),
            interactionStore: MomentInteractionStore(logTag: "DynamicsPageTests"),
            actions: .init(
                onRefresh: { false }, onNearEndAppear: {}, onOpenPost: { _ in }, onOpenProfile: { _ in },
                onOpenVideo: { _ in }, onOpenArticle: { _ in }, onOpenLiveRoom: { _ in }, onImageTap: { _ in },
                onRepost: { _ in }, onComment: { _ in }, onLike: { _ in },
                peopleHeaderActions: .init(onSelectAll: {}, onSelect: { _ in }, onMore: {}, onLoadMore: {}, onRetry: {}),
                onRetry: {}, onSignIn: {}
            ), onOpenURL: { _ in }
        )
        all.collectionView.layoutIfNeeded()
        try #require(all.collectionView.contentSize.height > all.collectionView.bounds.height + 210)
        all.collectionView.contentOffset.y = 210
        render(page, .article)
        let article = try #require(page.activeFeed)
        #expect(article !== all)
        #expect(!all.collectionView.scrollsToTop && article.collectionView.scrollsToTop)
        #expect(all.view.accessibilityElementsHidden && !all.view.isUserInteractionEnabled)
        #expect(!article.view.accessibilityElementsHidden && article.view.isUserInteractionEnabled)
        page.applyHostEnvironment(.init(isTabSelected: true, scrollToTopTick: 3))
        render(page, .article)
        render(page, .all)
        #expect(page.children.count == 2)
        #expect(page.activeFeed === all)
        #expect(all.collectionView.contentOffset.y == 210)
        page.applyHostEnvironment(.init(isTabSelected: false, scrollToTopTick: 3))
        render(page, .all)
        #expect(!all.collectionView.scrollsToTop && !article.collectionView.scrollsToTop)
        page.tearDown()
        #expect(page.children.isEmpty && page.activeFeed == nil)
    }

    @Test func phoneComposeRemainsInlineAcrossFold() {
        #expect(DynamicsPageHeader.inlineCompose(idiom: .phone, regular: false))
        #expect(DynamicsPageHeader.inlineCompose(idiom: .phone, regular: true))
        #expect(DynamicsPageHeader.inlineCompose(idiom: .pad, regular: false))
        #expect(!DynamicsPageHeader.inlineCompose(idiom: .pad, regular: true))
    }

    @Test func narrowHeaderKeepsControlsReachable() throws {
        let page = DynamicsPageController()
        page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        render(page, .all)
        let row = try #require(page.view.subviews.compactMap { $0 as? UIStackView }.first)
        let compose = try #require(row.arrangedSubviews.first { $0.accessibilityIdentifier == "dynamics.compose" })
        let group = try #require(row.arrangedSubviews.first { $0.accessibilityIdentifier == "dynamics.group" } as? UIButton)
        #expect(compose.frame.width >= 44 && compose.frame.maxX <= row.bounds.width)
        #expect(compose.frame.height >= 44 && group.frame.height >= 44)
        #expect(group.frame.width >= 44 && !group.frame.intersects(compose.frame))
        #expect(group.menu?.children.count == 3)
        let menu = group.menu
        render(page, .all)
        #expect(group.menu === menu)
        #expect((row.arrangedSubviews.first?.frame.width ?? 0) > 80)
        #expect((page.activeFeed?.view.frame.height ?? 0) > 0)
        render(page, .article, compact: false)
        #expect(compose.isHidden && group.isHidden)
        page.tearDown()
    }

    @Test func newerGroupWinsEvenWhenPreviousRequestFinishesLast() async {
        let store = DynamicsFollowGroupStore()
        var updates: [Set<Int>?] = []
        await store.selectTag(first, fetch: { _, _ in
            await store.selectTag(second, fetch: { _, _ in [22] }) { updates.append($0) }
            return [11]
        }) { updates.append($0) }
        #expect(updates == [Set([22])])
        #expect(store.selectedTag?.tagid == second.tagid)
        #expect(!store.isLoadingMembers)
        await store.selectTag(first, fetch: { _, _ in
            store.reset()
            return [11]
        }) { updates.append($0) }
        #expect(updates.count == 1 && store.selectedTag == nil)
    }

    @Test func failedSecondPageDoesNotCommitPartialMembers() async {
        let store = DynamicsFollowGroupStore()
        var visible: Set<Int>?
        await store.selectTag(second, fetch: { _, _ in [22] }) { visible = $0 }
        await store.selectTag(first, fetch: { _, page in
            if page == 1 { return Array(0..<50) }
            throw URLError(.timedOut)
        }) { visible = $0 }
        #expect(visible == [22] && store.selectedTag?.tagid == second.tagid)
        await store.selectTag(first, fetch: { _, _ in [42] }) { visible = $0 }
        #expect(visible == [42])
        await store.selectTag(nil) { visible = $0 }
        #expect(visible == nil && !store.isLoadingMembers)
    }
}
