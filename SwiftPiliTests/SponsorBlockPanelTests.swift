import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct SponsorBlockPanelTests {
    @MainActor @Observable
    fileprivate final class Client: SponsorBlockPanelClient {
        var source: SponsorBlockSource?
        var duration = 120.0
        var displayTime = 0.0
        var segments: [SponsorSegment] = []
        var isLoading = false
        var seeks: [Double] = []
        var votes: [(String, Int)] = []
        var submissions: [SponsorBlockSubmission] = []
        var onVote: (() throws -> Void)?
        var onSubmit: (() throws -> Void)?

        func seek(to time: Double) { seeks.append(time) }
        func vote(uuid: String, type: Int) async throws {
            votes.append((uuid, type))
            try onVote?()
        }

        func submit(_ payload: SponsorBlockSubmission, source: SponsorBlockSource) async throws {
            #expect(source == self.source)
            submissions.append(payload)
            try onSubmit?()
        }
    }

    private func selection() -> SponsorBlockSource {
        SponsorBlockSource(
            playback: .init(owner: .init(owner: "panel", generation: 1), videoID: "BV1", cid: 42),
            server: URL(string: "https://example.invalid")!
        )
    }

    private func segment(_ source: SponsorBlockSource, point: Bool = false) -> SponsorSegment {
        SponsorSegment(uuid: point ? "point" : "range", serverUUID: "server", source: source,
                       category: point ? .poiHighlight : .sponsor, actionType: point ? .poi : .skip,
                       start: 5.75, end: point ? 5.75 : 65.5, videoDuration: 120, locked: false, votes: 0, cid: nil)
    }

    private func panel(_ client: Client, overlay: Bool = false) -> SponsorBlockPanelController {
        let panel = SponsorBlockPanelController(client: client, overlay: overlay)
        panel.loadViewIfNeeded()
        return panel
    }

    private func row(_ panel: SponsorBlockPanelController, _ index: Int = 0) throws -> SponsorBlockPanelSegmentCell {
        let cell = panel.tableView(panel.table, cellForRowAt: IndexPath(row: index, section: 0))
        return try #require(cell as? SponsorBlockPanelSegmentCell)
    }

    @Test func rangeRequiresFiniteDurationOrderedMarksAndExactSelection() throws {
        let source = selection()
        var draft = SponsorBlockPanelDraft()
        for time in [-0.5, .nan, .infinity, Double(Int.max)] {
            draft.mark(isStart: true, time: time, source: source)
            #expect(draft.start == nil)
        }
        draft.mark(isStart: true, time: 0, source: nil)
        #expect(draft.start == nil)
        draft.mark(isStart: true, time: 2.5, source: source)
        for end in [0.0, 2.5] {
            draft.mark(isStart: false, time: end, source: source)
            #expect(draft.submission(for: source, duration: 120) == nil)
        }
        draft.mark(isStart: false, time: 2.75, source: source)
        for duration in [0.0, -1.0, .nan, .infinity] {
            #expect(draft.submission(for: source, duration: duration) == nil)
        }
        let pending = try #require(draft.submission(for: source, duration: 120))
        #expect(pending.payload.start == 2.5 && pending.payload.end == 2.75)
        #expect(pending.payload.actionType == .skip && pending.payload.category == .sponsor)
        let reselected = selection()
        #expect(draft.submission(for: reselected, duration: 120) == nil)
        draft.mark(isStart: false, time: 8, source: reselected)
        #expect(draft.start == nil && draft.end == 8)
    }

    @Test func highlightNeedsOnlyStartAndRestoresRangeBehavior() throws {
        let client = Client()
        client.source = selection()
        let page = panel(client)
        func select(_ category: SponsorCategory) throws {
            let actions = try #require(page.category.menu?.children as? [UIAction])
            #expect(actions.map(\.title) == SponsorCategory.submittable.map(\.displayName))
            let action = try #require(actions.first { $0.title == category.displayName })
            page.category.sendAction(action)
        }
        page.behavior.selectedSegmentIndex = 1
        page.behavior.sendActions(for: .valueChanged)
        client.displayTime = 5.75
        page.start.button.sendActions(for: .touchUpInside)
        #expect(page.start.time.text == "0:05" && !page.submitButton.isEnabled)
        try select(.poiHighlight)
        #expect(page.tableView(page.table, numberOfRowsInSection: 1) == 4)
        #expect(page.submitButton.isEnabled)
        let point = try #require(page.draft.submission(for: client.source, duration: client.duration))
        #expect(point.payload.actionType == .poi && point.payload.end == 5.75)
        try select(.intro)
        #expect(page.tableView(page.table, numberOfRowsInSection: 1) == 5)
        #expect(!page.submitButton.isEnabled && page.draft.actionType == .mute)
        #expect(point.payload.category == .poiHighlight)
    }

    @Test func submitIsSingleFlightAndRetryPreservesTheConfirmedPayload() async throws {
        let client = Client()
        client.source = selection()
        let page = panel(client)
        page.start.button.sendActions(for: .touchUpInside)
        client.displayTime = 10.25
        page.end.button.sendActions(for: .touchUpInside)
        let pending = try #require(page.draft.submission(for: client.source, duration: client.duration))
        client.onSubmit = { throw SponsorBlockError.rejected("retry") }
        page.submit(pending)
        page.submit(pending)
        #expect(!page.start.button.isEnabled && !page.end.button.isEnabled && page.submitButton.isHidden)
        await page.submitTask?.value
        #expect(client.submissions.count == 1 && page.errorMessage == "retry")
        #expect(page.draft.end == 10.25 && page.submitButton.isEnabled)
        client.onSubmit = nil
        client.duration = 180
        page.submit(pending)
        await page.submitTask?.value
        #expect(client.submissions.count == 2 && client.submissions.last?.videoDuration == 120)
        #expect(page.draft.start == nil && page.draft.end == nil && !page.submitButton.isEnabled)
        #expect(page.start.button.isEnabled && !page.submitButton.isHidden)
    }

    @Test func rejectedSubmissionAfterSourceChangeDoesNotAlertOnNewSelection() async throws {
        let client = Client()
        let original = selection()
        let next = selection()
        client.source = original
        let page = panel(client)
        page.start.button.sendActions(for: .touchUpInside)
        client.displayTime = 20
        page.end.button.sendActions(for: .touchUpInside)
        let pending = try #require(page.draft.submission(for: original, duration: 120))
        client.onSubmit = { [weak client] in
            client?.source = next
            throw SponsorBlockError.rejected("old selection")
        }
        page.submit(pending)
        await page.submitTask?.value
        #expect(client.submissions.count == 1 && client.source == next)
        #expect(page.errorMessage == nil && !page.submitButton.isEnabled)
        #expect(page.submitTask == nil && page.start.button.isEnabled)
    }

    @Test func staleConfirmationAndRowCannotWriteOrCloseBeforeObservationRefreshes() throws {
        let client = Client()
        let source = selection()
        client.source = source
        client.segments = [segment(source)]
        let page = panel(client)
        var closes = 0
        page.onClose = { closes += 1 }
        let old = try row(page)
        page.start.button.sendActions(for: .touchUpInside)
        client.displayTime = 9
        page.end.button.sendActions(for: .touchUpInside)
        let pending = try #require(page.draft.submission(for: source, duration: 120))
        client.source = selection()
        old.jump.sendActions(for: .touchUpInside)
        old.up.sendActions(for: .touchUpInside)
        page.submit(pending)
        #expect(closes == 0 && client.seeks.isEmpty && page.voteTask == nil && page.submitTask == nil)
    }

    @Test func voteLocksAllRowsAndSuppressesCancellationAndLateErrors() async throws {
        let client = Client()
        let source = selection()
        client.source = source
        client.segments = [segment(source), segment(source, point: true)]
        let page = panel(client)
        let range = try row(page)
        let point = try row(page, 1)
        #expect(range.time.text == "0:05 – 1:05" && point.time.text == "0:05")
        client.onVote = { throw CancellationError() }
        range.up.sendActions(for: .touchUpInside)
        point.down.sendActions(for: .touchUpInside)
        let active = try row(page)
        let other = try row(page, 1)
        #expect(active.spinner.isAnimating && active.up.isHidden && active.down.isHidden)
        #expect(!other.up.isEnabled && !other.down.isEnabled && other.jump.isEnabled)
        await page.voteTask?.value
        #expect(client.votes.count == 1 && client.votes.first?.1 == 1)
        #expect(page.errorMessage == nil && page.voting == nil)
        client.onVote = { [weak client] in
            client?.source = nil
            throw SponsorBlockError.rateLimited
        }
        point.down.sendActions(for: .touchUpInside)
        await page.voteTask?.value
        #expect(client.votes.last?.0 == "point" && client.votes.last?.1 == 0)
        #expect(page.errorMessage == nil)
    }

    @Test func overlayCloseAndSheetJumpCloseOnlyOnce() throws {
        let client = Client()
        let overlay = panel(client, overlay: true)
        #expect(overlay.overrideUserInterfaceStyle == .dark && overlay.table.style == .insetGrouped)
        #expect(!overlay.start.button.isEnabled && !overlay.end.button.isEnabled)
        var closes = 0
        overlay.onClose = { closes += 1 }
        overlay.done.sendActions(for: .touchUpInside)
        overlay.done.sendActions(for: .touchUpInside)
        #expect(closes == 1)
        let source = selection()
        client.source = source
        client.segments = [segment(source)]
        let sheet = panel(client)
        #expect(sheet.navigationItem.leftBarButtonItem?.action == #selector(SponsorBlockPanelController.close))
        sheet.onClose = { closes += 1 }
        let cell = try row(sheet)
        cell.jump.sendActions(for: .touchUpInside)
        cell.jump.sendActions(for: .touchUpInside)
        #expect(client.seeks == [5.75] && closes == 2)
    }
}
