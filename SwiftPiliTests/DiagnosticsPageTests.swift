import Foundation
import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Diagnostics settings pages")
struct DiagnosticsPageTests {
    private func find<T: UIView>(_ type: T.Type, in root: UIView) -> T? {
        if let match = root as? T { return match }
        for child in root.subviews {
            if let match = find(type, in: child) { return match }
        }
        return nil
    }

    @Test func reportsPreserveStoreOrderCopyFormatAndRefreshRevision() async {
        let state = HangReportPageState()
        var copied: String?
        state.copyAll { copied = $0 }
        #expect(copied == nil && !state.copied)
        let newer = HangReportStore.Entry(id: UUID(), capturedAt: Date(timeIntervalSince1970: 86400), text: "A\nB")
        let older = HangReportStore.Entry(id: UUID(), capturedAt: Date(timeIntervalSince1970: 0), text: "C")
        await state.load {
            state.refresh()
            await state.load { [newer, older] }
            return [older]
        }
        #expect(state.entries == [newer, older])
        state.copyAll { copied = $0 }
        let first = newer.capturedAt.formatted(date: .abbreviated, time: .standard)
        let last = older.capturedAt.formatted(date: .abbreviated, time: .standard)
        #expect(copied == "captured \(first)\nA\nB\n\n----\n\ncaptured \(last)\nC")
        #expect(state.copied)
        state.refresh()
        #expect(!state.copied && state.entries.count == 2)
        let cancelled = Task { @MainActor in await state.load { [] } }
        cancelled.cancel()
        await cancelled.value
        #expect(state.entries == [newer, older])
    }

    @Test func reportTableSwitchesBetweenEmptyAndSelectableMonospacedText() throws {
        let controller = HangReportPageController(style: .plain)
        controller.loadViewIfNeeded()
        let table = try #require(controller.tableView)
        #expect(controller.contentUnavailableConfiguration != nil)
        let entry = HangReportStore.Entry(id: UUID(), capturedAt: Date(), text: "verbatim\n   stack frame")
        controller.display([entry])
        #expect(controller.contentUnavailableConfiguration == nil)
        #expect(table.numberOfRows(inSection: 0) == 1)
        let cell = controller.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let text = try #require(find(UITextView.self, in: cell))
        #expect(text.text == entry.text && text.isSelectable && !text.isEditable && !text.isScrollEnabled)
        #expect(text.font?.pointSize == 10)
        #expect(text.font?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        controller.display([])
        #expect(controller.contentUnavailableConfiguration != nil && table.numberOfRows(inSection: 0) == 0)
    }

    @Test func commentValidationMatchesTrimmedDraft() {
        let validate = CommentCheckPageController.validationMessage(oid:message:)
        #expect(validate("0", " \n") == String(localized: "Please enter a positive video AID and comment before posting."))
        #expect(validate("-1", "text") == String(localized: "Please enter a positive video AID before posting."))
        #expect(validate(" 23 ", "\t") == String(localized: "Please enter comment text before posting."))
        #expect(validate(" 23 ", "  text\n") == nil)
    }

    @Test func postCapturesInputWhileEditorsStayLiveAndCancelRetiresOnlyOnce() throws {
        let operation = DiagnosticsCheck()
        let page = CommentCheckPageController(check: operation) { operation.session }
        page.loadViewIfNeeded()
        let table = try #require(page.tableView)
        func cell(_ section: Int, _ row: Int) -> UITableViewCell {
            page.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
        }
        let aid = try #require(find(UITextField.self, in: cell(0, 0)))
        let message = try #require(find(UITextView.self, in: cell(0, 1)))
        let post = try #require(find(UIButton.self, in: cell(1, 0)))
        #expect(aid.keyboardType == .numberPad && !post.isEnabled && table.numberOfRows(inSection: 0) == 3)
        aid.text = "42"
        aid.sendActions(for: .editingChanged)
        message.text = "first\nline"
        page.textViewDidChange(message)
        #expect(post.isEnabled && table.numberOfRows(inSection: 0) == 2)
        post.sendActions(for: .primaryActionTriggered)
        #expect(operation.posts == 1 && !post.isEnabled)
        #expect(page.tableView(table, titleForHeaderInSection: 2) == String(localized: "Comment being checked"))
        let captured = try #require(find(UITextView.self, in: cell(2, 1)))
        let spinner = try #require(find(UIActivityIndicatorView.self, in: cell(3, 0)))
        #expect(spinner.isAnimating && captured.isSelectable && !captured.isEditable)
        message.text = ""
        page.textViewDidChange(message)
        #expect(find(UITextView.self, in: cell(0, 1)) === message)
        #expect(captured.text == "first\nline" && table.numberOfRows(inSection: 0) == 2)
        let cancel = try #require(find(UIButton.self, in: cell(1, 1)))
        cancel.sendActions(for: .primaryActionTriggered)
        cancel.sendActions(for: .primaryActionTriggered)
        #expect(operation.retirements == 1 && table.numberOfSections == 2)
        #expect(table.numberOfRows(inSection: 0) == 3 && !post.isEnabled)
        page.tearDown()
    }

    @Test func retryVerifiesSameReplyAndRetiresOnAccountChange() async throws {
        let operation = DiagnosticsCheck()
        operation.input = .init(oid: 42, message: "posted", accountID: "1")
        operation.result = .init(outcome: .notFound, replyID: 73)
        let page = CommentCheckPageController(check: operation) { operation.session }
        page.loadViewIfNeeded()
        let table = try #require(page.tableView)
        #expect(page.tableView(table, titleForHeaderInSection: 3) == String(localized: "Result"))
        let retryCell = page.tableView(table, cellForRowAt: IndexPath(row: 1, section: 3))
        let retry = try #require(find(UIButton.self, in: retryCell))
        retry.sendActions(for: .primaryActionTriggered)
        #expect(operation.retries == 1 && operation.posts == 0 && operation.phase == .verifying)
        let status = page.tableView(table, cellForRowAt: IndexPath(row: 0, section: 3))
        #expect(find(UIStackView.self, in: status)?.accessibilityLabel == String(localized: "Comment posted — verifying visibility…"))
        operation.session = .init(account: "2", loggedIn: true, current: true, storageError: nil)
        for _ in 0..<50 where operation.retirements == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(operation.retirements == 1 && operation.input == nil && table.numberOfSections == 2)
        page.tearDown()
        retry.sendActions(for: .primaryActionTriggered)
        #expect(operation.retries == 1 && operation.posts == 0)
    }

    @Test func verificationCompletesWithoutEditingAndLeavingRetiresActions() async throws {
        let operation = DiagnosticsCheck()
        operation.input = .init(oid: 42, message: "posted", accountID: "1")
        operation.phase = .verifying
        let page = CommentCheckPageController(check: operation) { operation.session }
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        let table = try #require(page.tableView)
        func cell(_ section: Int, _ row: Int) -> UITableViewCell {
            page.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
        }
        let aid = try #require(find(UITextField.self, in: cell(0, 0)))
        let draft = try #require(find(UITextView.self, in: cell(0, 1)))
        let post = try #require(find(UIButton.self, in: cell(1, 0)))
        aid.text = "42"
        draft.text = "next draft"
        page.textViewDidChange(draft)
        #expect(!post.isEnabled)
        operation.result = .init(outcome: .visible, replyID: 73)
        operation.phase = nil
        for _ in 0..<50 where !post.isEnabled { try await Task.sleep(for: .milliseconds(5)) }
        #expect(post.isEnabled && table.numberOfRows(inSection: 1) == 1)
        #expect(page.tableView(table, titleForHeaderInSection: 3) == String(localized: "Result"))
        #expect(table.numberOfRows(inSection: 3) == 1)
        #expect(find(UILabel.self, in: cell(3, 0))?.text == String(localized: "Comment is publicly visible"))
        #expect(operation.posts == 0)
        page.beginAppearanceTransition(false, animated: false)
        #expect(!post.isEnabled)
        post.sendActions(for: .primaryActionTriggered)
        #expect(operation.posts == 0)
        #expect(operation.retirements == 0)
        page.endAppearanceTransition()
        #expect(operation.retirements == 1)
        #expect(operation.result == nil)
        // A retained control can still deliver a programmatic action after disappearance.
        post.isEnabled = true
        post.sendActions(for: .primaryActionTriggered)
        #expect(operation.posts == 0)
        page.tearDown()
        post.isEnabled = true
        post.sendActions(for: .primaryActionTriggered)
        #expect(operation.posts == 0)
        #expect(operation.retirements == 1)
    }

    @Test func storageErrorTakesPrecedenceOverExpiredAccessAndLoginHasItsOwnSection() throws {
        let operation = DiagnosticsCheck()
        operation.session = .init(account: nil, loggedIn: false, current: false, storageError: "storage failed")
        let page = CommentCheckPageController(check: operation) { operation.session }
        page.loadViewIfNeeded()
        let table = try #require(page.tableView)
        #expect(table.numberOfSections == 4)
        let error = page.tableView(table, cellForRowAt: IndexPath(row: 0, section: 2))
        let login = page.tableView(table, cellForRowAt: IndexPath(row: 0, section: 3))
        #expect(find(UILabel.self, in: error)?.text == "storage failed")
        #expect(find(UILabel.self, in: login)?.text == String(localized: "Login required to post comments"))
        page.tearDown()
    }
}

@MainActor @Observable
private final class DiagnosticsCheck: CommentCheckRunning {
    var session = CommentCheckPageController.Session(account: "1", loggedIn: true, current: true, storageError: nil)
    var input: CommentCheckOperation.Input?
    var phase: CommentCheckOperation.Phase?
    var result: CommentCheckOperation.Result?
    var canRetryVerification: Bool { result?.replyID != nil && result?.outcome != .visible && phase == nil }
    var posts = 0
    var retries = 0
    var retirements = 0

    func canPost(oid: String, message: String) -> Bool {
        phase == nil && CommentCheckPageController.validationMessage(oid: oid, message: message) == nil
    }

    func post(oid: String, message: String) {
        posts += 1
        input = .init(oid: Int(oid) ?? 0, message: message, accountID: "1")
        phase = .posting
    }

    func retryVerification() {
        retries += 1
        phase = .verifying
        result = nil
    }

    func retire() {
        retirements += 1
        input = nil
        phase = nil
        result = nil
    }
}
