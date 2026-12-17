import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native repost sheet")
struct RepostPageTests {
    private func quote(_ dynamic: String = "{}", id: String = "42") throws -> RepostPageQuote {
        let item = try JSONDecoder().decode(DynamicFeedResult.DynamicItem.self, from: Data("""
        {"id_str":"\(id)","modules":{"module_author":{"name":"Author"},"module_dynamic":\(dynamic)}}
        """.utf8))
        return RepostPageQuote(item)
    }

    @Test func quotePrefersDescriptionThenMajorContent() throws {
        let described = try quote(#"{"desc":{"text":"Body"},"major":{"archive":{"title":"Video"}}}"#)
        #expect(described.author == "@Author")
        #expect(described.summary == "Body")
        let video = try quote(#"{"desc":{"text":""},"major":{"archive":{"title":"Video"},"opus":{"title":"Opus"}}}"#)
        #expect(video.summary == "Video")
        let opus = try quote(#"{"major":{"opus":{"summary":{"text":"Excerpt"}},"article":{"title":"Article"}}}"#)
        #expect(opus.summary == "Excerpt")
        let empty = try quote()
        #expect(empty.summary == "动态")
    }

    @Test func editorSurvivesUpdatesAndFailureThenAllowsEmptyRepost() async throws {
        var messages: [String] = []
        var dismissals = 0
        let page = RepostPageController()
        page.loadViewIfNeeded()
        page.update(quote: try quote(), canPost: { true }, onRepost: { _ in
            Issue.record("Used a superseded callback")
            return false
        }, onClose: {})
        let editor = page.editor
        editor.text = "  first\nsecond  \n"
        editor.selectedRange = NSRange(location: 2, length: 5)
        page.textViewDidChange(editor)
        page.update(quote: try quote(#"{"desc":{"text":"Updated"}}"#), canPost: { true }, onRepost: { message in
            messages.append(message)
            return messages.count == 2
        }, onClose: { dismissals += 1 })
        #expect(editor.selectedRange == NSRange(location: 2, length: 5))
        #expect(editor.keyboardDismissMode == .interactive)
        page.submit()
        page.submit()
        let first = try #require(page.postTask)
        #expect(page.navigationItem.rightBarButtonItem?.customView is UIActivityIndicatorView)
        await first.value
        #expect(messages == ["first\nsecond"])
        #expect(editor.text == "  first\nsecond  \n")
        #expect(dismissals == 0 && page.postTask == nil)
        #expect(page.navigationItem.rightBarButtonItem?.title == String(localized: "Repost"))
        editor.text = " \n\t"
        page.submit()
        await page.postTask?.value
        #expect(messages == ["first\nsecond", ""])
        #expect(dismissals == 1)
    }

    @Test func staleIdentityBlocksSubmissionAndLateSuccess() async throws {
        var current = false
        var posts = 0
        let page = RepostPageController()
        page.loadViewIfNeeded()
        page.update(quote: try quote(), canPost: { current }, onRepost: { _ in
            posts += 1
            current = false
            return true
        }, onClose: { Issue.record("Stale result dismissed the sheet") })
        page.submit()
        #expect(page.postTask == nil)
        current = true
        page.submit()
        await page.postTask?.value
        #expect(posts == 1 && page.postTask == nil)
    }

    @Test func cancelRetiresQueuedWorkAndDismissesOnce() async throws {
        let page = RepostPageController()
        var dismissals = 0
        page.loadViewIfNeeded()
        page.update(quote: try quote(), canPost: { true }, onRepost: { _ in
            Issue.record("Cancelled work reached the publisher")
            return true
        }, onClose: { dismissals += 1 })
        page.submit()
        let task = try #require(page.postTask)
        page.cancel()
        page.cancel()
        await task.value
        #expect(task.isCancelled && dismissals == 1)
    }

    @Test func replacingPostCancelsOldSubmissionAndClearsOnlyItsDraft() async throws {
        let page = RepostPageController()
        page.loadViewIfNeeded()
        var sent: [String] = []
        func update(_ id: String) throws {
            page.update(quote: try quote(id: id), canPost: { true }, onRepost: {
                sent.append($0)
                return false
            }, onClose: {})
        }
        try update("42")
        page.editor.text = "first"
        page.submit()
        let old = try #require(page.postTask)
        try update("43")
        #expect(!page.editor.hasText && page.postTask == nil)
        page.editor.text = "second"
        page.submit()
        await old.value
        await page.postTask?.value
        #expect(old.isCancelled && sent == ["second"])
        page.stop()
        try update("43")
        page.submit()
        #expect(page.postTask == nil)
    }
}
