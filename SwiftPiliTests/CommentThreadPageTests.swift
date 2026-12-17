import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native comment thread page")
struct CommentThreadPageTests {
    private func comment(_ id: Int) throws -> CommentResult.CommentItem {
        try JSONDecoder().decode(CommentResult.CommentItem.self, from: Data("""
        {"rpid":\(id),"oid":123,"mid":8888,"rcount":1,"like":0,"ctime":1700000000,
         "member":{"mid":"8888","uname":"Author","avatar":""},"content":{"message":"Body"}}
        """.utf8))
    }

    @Test func nativeThreadRouteConfiguresAndTearsDownPage() throws {
        let target = CommentThreadRouteTarget(oid: 123, type: 17, upMid: nil,
                                              highlightRpid: nil, root: try comment(51))
        let input = NativeRouteInput(destination: .thread(target),
                                     coordinator: AppCoordinator(playbackHookProvider: { nil }),
                                     environment: .init(), motion: .current, bottomInset: 34,
                                     scrollTick: 0, covers: CoverPresentationStore.shared.presentation)
        let route = input.makePage()
        let page = try #require(route.controller as? CommentThreadPageController)
        route.apply(input, initial: true)
        #expect(page.feed.config.keyboardDismissMode == .interactive)
        let host = try #require(page.view.subviews.compactMap { $0 as? ContentFilterUndoToastHost }.first)
        route.detach()
        #expect(host.superview == nil)
    }

    @Test func localDraftBelongsToOneThread() {
        let page = CommentThreadPageController()
        defer { page.tearDown() }
        let id = CommentThreadTarget.Identity(oid: 123, type: 17, rootRpid: 51)
        let first = page.localStore(for: id)
        first.commentText = "draft"
        #expect(page.localStore(for: id) === first)
        let next = page.localStore(for: .init(oid: 123, type: 17, rootRpid: 52))
        #expect(next !== first && next.commentText.isEmpty)
    }

    @Test func redisplayKeepsDraftAndUndoHostButUpdatesLinks() throws {
        let page = CommentThreadPageController()
        let target = CommentThreadTarget(oid: 123, type: 17, root: try comment(51))
        let input = CommentThreadPageController.Input(target: target)
        var opens: [String] = []
        let url = try #require(URL(string: "https://example.org"))
        page.display(input, environment: .init(openURL: { _ in opens.append("first") }), animated: false)
        let store = page.localStore(for: target.id)
        store.commentText = "draft"
        let host = try #require(page.view.subviews.compactMap { $0 as? ContentFilterUndoToastHost }.first)
        page.feed.hostEnvironment.openURL?(url)
        let next = CommentFeedEnvironment(snapshot: .init(colorScheme: .dark, horizontalSizeClass: .regular),
                                          openURL: { _ in opens.append("next") })
        page.display(input, environment: next, animated: true)
        page.feed.hostEnvironment.openURL?(url)
        #expect(opens == ["first", "next"])
        #expect(page.localStore(for: target.id) === store && store.commentText == "draft")
        #expect(page.feed.config.keyboardDismissMode == .interactive)
        #expect(page.view.subviews.filter { $0 is ContentFilterUndoToastHost }.count == 1)
        #expect(host.superview === page.view)
        CommentPresentationBridge<CommentThreadPageController>.dismantleUIViewController(page, coordinator: ())
        #expect(host.superview == nil)
    }

    @Test func embeddedUndoRespectsPresenterAndCommittedExit() throws {
        let page = CommentThreadPageController()
        defer { page.tearDown() }
        let session = CommentThreadNavigationSession()
        let target = CommentThreadTarget(oid: 123, type: 17, root: try comment(51))
        var input = CommentThreadPageController.Input(target: target, isStandalonePage: false,
                                                      navigationSession: session, presentsUndo: false)
        page.display(input, environment: .init(), animated: false)
        #expect(!page.view.subviews.contains { $0 is ContentFilterUndoToastHost })
        input.presentsUndo = true
        page.display(input, environment: .init(), animated: false)
        let host = try #require(page.view.subviews.compactMap { $0 as? ContentFilterUndoToastHost }.first)
        session.end()
        page.display(input, environment: .init(), animated: false)
        #expect(host.superview == nil)
    }

    @Test func reusedRowForwardsCurrentActionsButCannotDeleteReplacementReply() async throws {
        let context = CommentThreadStore.Context(oid: 123, root: try comment(51), type: 17)
        let result = CommentResult(replies: [try comment(52)], page: .init(count: 1, num: nil, size: nil), cursorIsEnd: true)
        let store = CommentThreadStore(requests: .init(getReplies: { _, _ in result }))
        await store.loadMore(in: context)
        let page = CommentThreadPageController()
        var profiles: [String] = []
        func update(_ name: String) {
            let content = CommentThreadContent(thread: store, threadContext: context, onAvatarTap: { _ in profiles.append(name) })
            page.update(content, environment: .init())
        }
        update("old")
        let first = try #require(page.feed.config.items.first)
        guard case .row(let make) = first.content else { Issue.record("Expected reply row"); return }
        let row = make()
        update("new")
        row.onAvatarTap?(8888)
        let refresh = try #require(store.prepareRefresh(in: context))
        await store.perform(refresh)
        row.onDelete?()
        row.onAvatarTap?(8888)
        update("latest")
        let latest = try #require(page.feed.config.items.first)
        #expect(latest.needsUpdate(from: first))
        guard case .row(let makeLatest) = latest.content else { Issue.record("Expected reply row"); return }
        let replacement = makeLatest()
        replacement.onAvatarTap?(8888)
        page.tearDown()
        replacement.onAvatarTap?(8888)
        replacement.onDelete?()
        #expect(profiles == ["new", "latest"])
        #expect(store.replies.map(\.rpid) == [52])
    }
}
