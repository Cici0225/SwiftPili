import UIKit
import Testing
@testable import SwiftPili

@MainActor
struct DetailCompanionPanelTests {
    @Test func portraitUsesInlineDetailsAtRegularWidth() {
        for size in [CGSize(width: 669, height: 951), CGSize(width: 430, height: 932),
                     CGSize(width: 834, height: 1194), .zero] {
            #expect(!DetailSplitPolicy.usesSplit(isRegularWidth: true, supportsPadSplit: true, containerSize: size))
        }
        #expect(DetailSplitPolicy.usesSplit(isRegularWidth: true, supportsPadSplit: true,
                                            containerSize: CGSize(width: 951, height: 669)))
    }

    @Test func commentsFillTheSideColumnAcrossResizes() {
        let panel = UIView(frame: CGRect(x: 0, y: 0, width: 340, height: 410))
        let thread = UIView()
        DetailCompanionPanel.embed(thread, in: panel)
        for width: CGFloat in [340, 420, 620, 340] {
            panel.frame.size.width = width
            panel.layoutIfNeeded()
            #expect(panel.subviews == [thread])
            #expect(thread.frame == panel.bounds)
            #expect(!thread.isHidden)
        }
    }
}
