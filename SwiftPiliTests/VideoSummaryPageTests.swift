import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Video summary page")
struct VideoSummaryPageTests {
    private typealias Page = VideoSummaryPageController
    private typealias Result = VideoConclusionResponse.ModelResult

    private var parts: [Page.Part] {
        [Page.Part(.init(cid: 31, page: 1, part: "", duration: 50, dimension: nil)),
         Page.Part(.init(cid: 32, page: 2, part: "Extras", duration: 40, dimension: nil))]
    }

    private var summary: Result {
        .init(resultType: 1, summary: "  Overview\n", outline: [
            .init(title: "Intro", timestamp: 0, partOutline: [
                .init(timestamp: 4.5, content: "Topic"), .init(timestamp: 4.5, content: "Topic"),
            ]),
            .init(title: "Next", timestamp: 15, partOutline: []),
        ])
    }

    private func descendants<T: UIView>(_ root: UIView, _ type: T.Type) -> [T] {
        root.subviews.flatMap { child in
            [child as? T].compactMap { $0 } + descendants(child, type)
        }
    }

    private func display(_ page: Page, cid: Int = 31, content: Page.Content, at time: TimeInterval? = nil,
                         onPart: @escaping (Int) -> Void = { _ in }, onSeek: @escaping (TimeInterval) -> Void = { _ in },
                         onDone: @escaping () -> Void = {}) {
        let active = time.flatMap { summary.activeOutlinePosition(at: $0) }
        page.update(bvid: "BV1", cid: cid, parts: parts, content: content, active: active,
                    accent: .orange, border: .separator, onPart: onPart, onSeek: onSeek, onDone: onDone)
    }

    @Test func capsuleTracksCountAndReplacesItsAction() {
        let entry = VideoSummaryCapsule(frame: .zero)
        var opens = 0
        entry.configure(sectionCount: 0, accent: .blue) { opens += 10 }
        let compact = entry.intrinsicContentSize
        #expect(compact.height == 30 && entry.accessibilityValue == nil)
        #expect(entry.accessibilityIdentifier == "video.detail.aiSummaryCapsule")
        entry.configure(sectionCount: 3, accent: .orange) { opens += 1 }
        #expect(entry.intrinsicContentSize.width > compact.width)
        #expect(entry.accessibilityValue == String(localized: "\(3) sections"))
        entry.sendActions(for: .touchUpInside)
        #expect(opens == 1)
    }

    @Test func partSwitchRetainsRailAndRemovesStaleSummaryActions() throws {
        let page = Page()
        var selected: [Int] = []
        var seeks: [TimeInterval] = []
        display(page, content: .summary(summary), onPart: { selected.append($0) }, onSeek: { seeks.append($0) })
        let chips = descendants(page.view, VideoSummaryPartChip.self)
        #expect(chips.compactMap(\.accessibilityLabel) == ["P1", "P2 Extras"])
        let second = try #require(chips.last)
        let oldRow = try #require(descendants(page.view, VideoSummaryOutlineRow.self).first)
        second.sendActions(for: .touchUpInside)
        #expect(selected == [32] && seeks.isEmpty)
        display(page, cid: 32, content: .loading, onSeek: { seeks.append($0) })
        #expect(descendants(page.view, VideoSummaryPartChip.self).last === second)
        #expect(second.isSelected)
        #expect(descendants(page.view, UIActivityIndicatorView.self).first?.isAnimating == true)
        #expect(descendants(page.view, VideoSummaryOutlineRow.self).isEmpty)
        oldRow.sendActions(for: .touchUpInside)
        #expect(seeks.isEmpty)
        display(page, cid: 32, content: .unavailable)
        #expect(descendants(page.view, UIActivityIndicatorView.self).isEmpty)
        #expect(descendants(page.view, UIContentUnavailableView.self).count == 1)
    }

    @Test func playbackMovesHighlightWithoutReplacingTextSelectionOrRows() throws {
        let page = Page()
        display(page, content: .summary(summary), at: 5)
        let text = try #require(descendants(page.view, UITextView.self).first)
        #expect(text.text == "Overview" && text.isSelectable && !text.isEditable)
        text.selectedRange = NSRange(location: 1, length: 3)
        let rows = descendants(page.view, VideoSummaryOutlineRow.self)
        #expect(rows.map(\.isSelected) == [true, false, true, false])
        var seeks: [TimeInterval] = []
        display(page, content: .summary(summary), at: 15, onSeek: { seeks.append($0) })
        #expect(rows.map(\.isSelected) == [false, false, false, true])
        #expect(descendants(page.view, UITextView.self).first === text)
        #expect(text.selectedRange == NSRange(location: 1, length: 3))
        rows.forEach { $0.sendActions(for: .touchUpInside) }
        #expect(seeks == [0, 4.5, 4.5, 15])
        display(page, content: .summary(summary))
        #expect(!rows.contains { $0.isSelected })
    }

    @Test func doneDoesNotSeekAndDismantleDropsCallbacks() throws {
        let page = Page()
        var actions: [String] = []
        display(page, content: .summary(summary), onPart: { _ in actions.append("part") },
                onSeek: { _ in actions.append("seek") }, onDone: { actions.append("done") })
        let chip = try #require(descendants(page.view, VideoSummaryPartChip.self).first)
        let row = try #require(descendants(page.view, VideoSummaryOutlineRow.self).first)
        page.done()
        #expect(actions == ["done"])
        page.tearDown()
        chip.sendActions(for: .touchUpInside)
        row.sendActions(for: .touchUpInside)
        page.done()
        #expect(actions == ["done"])
    }

    @Test func narrowOutlineWrapsWithoutCompressingTimestamp() throws {
        let row = VideoSummaryOutlineRow(seconds: 3661, title: String(repeating: "Chapter title ", count: 6),
                                         prominent: true)
        row.update(active: true, accent: .orange)
        let fit = row.systemLayoutSizeFitting(CGSize(width: 240, height: 0),
                                              withHorizontalFittingPriority: .required,
                                              verticalFittingPriority: .fittingSizeLevel)
        row.frame = CGRect(origin: .zero, size: fit)
        row.layoutIfNeeded()
        let labels = descendants(row, UILabel.self)
        let time = try #require(labels.first { $0.text == "1:01:01" })
        let title = try #require(labels.first { $0 !== time })
        #expect(time.bounds.width >= time.intrinsicContentSize.width - 1)
        #expect(title.bounds.height > title.font.lineHeight * 2)
        #expect(!title.frame.intersects(time.frame))
        #expect(title.frame.maxY <= row.bounds.height + 1)
    }

    @Test func singlePartOutlineOnlyOmitsRailAndEmptySummary() {
        let page = Page()
        let outline = Result(resultType: 1, summary: " \n", outline: summary.outline)
        page.update(bvid: "BV1", cid: 31, parts: Array(parts.prefix(1)), content: .summary(outline), active: nil,
                    accent: .blue, border: .separator, onPart: { _ in }, onSeek: { _ in }, onDone: {})
        #expect(descendants(page.view, VideoSummaryPartChip.self).isEmpty)
        #expect(descendants(page.view, UITextView.self).isEmpty)
        #expect(descendants(page.view, VideoSummaryOutlineRow.self).count == 4)
    }
}
