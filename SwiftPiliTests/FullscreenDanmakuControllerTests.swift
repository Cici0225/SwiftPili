import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct FullscreenDanmakuControllerTests {
    @MainActor @Test func inlineNoticeExpiry() throws {
        let host = DanmakuNoticeHost(frame: CGRect(x: 0, y: 0, width: 320, height: 390))
        let first = DanmakuNotice(text: "Sent")
        let next = DanmakuNotice(text: "Sent")
        var expired: [DanmakuNotice] = []
        host.show(first) { expired.append($0) }
        host.show(next) { expired.append($0) }
        host.expire(first)
        host.layoutIfNeeded()
        let pill = try #require(host.subviews.first as? FullscreenDanmakuNoticeView)
        #expect(!host.isUserInteractionEnabled)
        #expect(pill.center.y == host.bounds.midY + FullscreenDanmakuNoticeView.verticalOffset)
        #expect(expired.isEmpty)
        host.expire(next)
        host.expire(next)
        #expect(expired == [next])
        #expect(host.subviews.isEmpty)

        host.show(first) { expired.append($0) }
        host.reset()
        host.expire(first)
        #expect(expired == [next])
        #expect(host.subviews.isEmpty)
    }

    typealias Controller = FullscreenDanmakuController
    typealias Draft = Controller.Draft

    @MainActor @Observable
    fileprivate final class Fixture {
        var current = true
        var fullscreen = true
        var requested = true
        var online = true
        var generation = 1
        var session = UUID()
        var receipt: Draft?
        var saved = ""
        var failure: PlayerViewModel.FullscreenDanmakuFailure?
        var posts: [String] = []
        var pending: CheckedContinuation<String?, Never>?
        var completed = false
        let stage = UIView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))

        func make() -> Controller {
            let context = PlayerScreenPresentationContext(screenID: UUID(), ownerLease: .init(owner: "fixture", generation: 1),
                route: .video(.bvid("BV1")), position: .init(tab: .home, sidebarID: nil, depth: 1),
                source: .vod(aid: 1, cid: 2, source: .ugc))
            let presentation = PlayerPresentationReceipt(id: UUID(), context: context)
            let client = Controller.Client(state: {
                .init(currentHost: self.current, fullscreen: self.fullscreen, requested: self.requested,
                      online: self.online, generation: self.generation, session: self.session, failure: self.failure)
            }, open: {
                let draft = Draft(presentation: presentation, accountSession: self.session)
                self.receipt = draft
                return (draft, self.saved)
            }, isCurrent: { $0 == self.receipt }, retain: { value, draft in
                guard self.receipt == draft else { return false }
                self.saved = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return true
            }, discard: { draft in
                guard self.receipt == draft else { return }
                self.saved = ""
                self.receipt = nil
            }, handOff: { self.failure = .init(receipt: $1, message: $0) }, takeFailure: {
                defer { self.failure = nil }
                return self.failure?.message
            }, close: { self.requested = false }, send: { value in
                self.posts.append(value)
                let result = await withCheckedContinuation { self.pending = $0 }
                self.completed = true
                return result
            })
            let controller = Controller(client: client)
            controller.attach(to: stage)
            return controller
        }

        func edit(_ controller: Controller, text: String = "  hello  ") throws -> FullscreenDanmakuInputView {
            let view = try #require(controller.input)
            view.field.text = text
            view.field.sendActions(for: .editingChanged)
            return view
        }

        func send(_ controller: Controller) async throws -> CheckedContinuation<String?, Never> {
            let view = try edit(controller)
            view.sendButton.sendActions(for: .touchUpInside)
            view.sendButton.sendActions(for: .touchUpInside)
            #expect(!view.field.isEnabled)
            for _ in 0..<100 where pending == nil { await Task.yield() }
            #expect(posts == ["hello"])
            return try #require(pending)
        }
    }

    @Test func stageResizeExitAndExplicitDiscard() async throws {
        let f = Fixture()
        let controller = f.make()
        defer { controller.detach() }
        let view = try f.edit(controller)
        f.stage.frame.size = CGSize(width: 390, height: 844)
        f.stage.layoutIfNeeded()
        #expect(view.frame == f.stage.bounds)
        f.requested = false
        f.fullscreen = false
        for _ in 0..<100 where controller.input != nil { await Task.yield() }
        #expect(f.saved == "hello" && controller.input == nil)
        f.fullscreen = true
        f.requested = true
        for _ in 0..<100 where controller.input == nil { await Task.yield() }
        let next = try #require(controller.input)
        #expect(next !== view && next.field.text == "hello")
        next.closeButton.sendActions(for: .touchUpInside)
        #expect(!f.requested && f.saved.isEmpty)
    }

    @Test func lateFailureHandsOffAfterHostDeallocation() async throws {
        let f = Fixture()
        var host: Controller? = f.make()
        let request = try await f.send(try #require(host))
        f.fullscreen = false
        host?.detach()
        host = nil
        request.resume(returning: "Offline")
        for _ in 0..<100 where f.failure == nil { await Task.yield() }
        #expect(f.saved == "hello" && f.failure?.message == "Offline")
    }

    @Test(arguments: [true, false]) func staleResultsCannotChangeNewDraft(accountChange: Bool) async throws {
        let f = Fixture()
        let controller = f.make()
        defer { controller.detach() }
        let request = try await f.send(controller)
        if accountChange { f.session = UUID() } else { f.generation += 1 }
        for _ in 0..<100 where f.requested { await Task.yield() }
        #expect(controller.input == nil)
        f.requested = true
        for _ in 0..<100 where controller.input == nil { await Task.yield() }
        let next = try f.edit(controller, text: "new")
        request.resume(returning: "old error")
        for _ in 0..<100 where !f.completed { await Task.yield() }
        #expect(f.completed && f.requested && f.failure == nil && f.saved.isEmpty)
        #expect(controller.notice == nil && controller.input === next && next.field.text == "new")
    }

    @Test(arguments: [true, false]) func completionAndNoticeAreScopedToHost(failed: Bool) async throws {
        let f = Fixture()
        let controller = f.make()
        let request = try await f.send(controller)
        request.resume(returning: failed ? "Failed" : nil)
        for _ in 0..<100 where controller.notice == nil { await Task.yield() }
        #expect(f.saved == (failed ? "hello" : ""))
        #expect(!f.requested && controller.input == nil)
        let notice = try #require(controller.notice)
        #expect(!notice.isUserInteractionEnabled && notice.superview === f.stage)
        controller.detach()
        #expect(notice.superview == nil)
        f.requested = true
        await Task.yield()
        #expect(controller.input == nil)
    }

    @Test func immediateCloseInvalidatesQueuedSend() async throws {
        let f = Fixture()
        let controller = f.make()
        defer { controller.detach() }
        let view = try f.edit(controller)
        view.sendButton.sendActions(for: .touchUpInside)
        #expect(controller.sending != nil)
        view.closeButton.sendActions(for: .touchUpInside)
        for _ in 0..<100 where controller.sending != nil && f.pending == nil { await Task.yield() }
        f.pending?.resume(returning: nil)
        #expect(controller.sending == nil && f.posts.isEmpty && f.receipt == nil)
    }

    @Test func noticeFitsShortAndWrappedMessages() {
        let notice = FullscreenDanmakuNoticeView(text: "Sent")
        let natural = notice.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        #expect(natural.width > 0 && natural.height > 0)
        notice.text = String(repeating: "Connection error. ", count: 6)
        let fitted = notice.systemLayoutSizeFitting(CGSize(width: 200, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        #expect(fitted.width == 200 && fitted.height > natural.height)
        notice.frame.size = fitted
        notice.layoutIfNeeded()
        #expect(notice.layer.cornerRadius == fitted.height / 2)
        let stage = UIView(frame: CGRect(x: 0, y: 0, width: 232, height: 390))
        notice.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(notice)
        NSLayoutConstraint.activate([
            notice.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            notice.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            notice.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
        stage.layoutIfNeeded()
        #expect(notice.bounds.width <= 200 && notice.bounds.height > natural.height)
    }

    @Test func closingWhileSendingDoesNotRestoreDiscardedText() async throws {
        let f = Fixture()
        let controller = f.make()
        defer { controller.detach() }
        let request = try await f.send(controller)
        controller.input?.closeButton.sendActions(for: .touchUpInside)
        request.resume(returning: "Late failure")
        for _ in 0..<100 where !f.completed { await Task.yield() }
        #expect(f.completed && !f.requested && f.saved.isEmpty)
        #expect(controller.input == nil && controller.notice == nil && f.failure == nil)
    }

    @Test func inactiveHostCannotStealFocus() {
        let f = Fixture()
        f.current = false
        let controller = f.make()
        #expect(controller.input == nil && f.requested)
        controller.detach()
    }
}
