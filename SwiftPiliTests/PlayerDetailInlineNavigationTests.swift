import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PlayerDetailInlineNavigationTests {
    @Test func keyboardMeasurementRechecksChangedRestingHeight() {
        let size = CGSize(width: 900, height: 600)
        let initial = PlayerDetailMeasurement.Sample(size: size, restingHeight: 640)
        let resized = PlayerDetailMeasurement.Sample(size: size, restingHeight: 641)
        #expect(initial != resized)
        #expect(!initial.keyboardDocked)
        #expect(resized.keyboardDocked)
        #expect(!PlayerDetailMeasurement.Sample(size: size, restingHeight: .infinity).keyboardDocked)
    }

    @Test func inactiveRouteDoesNotReserveSpaceOrReadExitChrome() {
        let view = PlayerDetailNavigationView(frame: CGRect(x: 0, y: 0, width: 320, height: 76))
        let actions = PlayerPageNavigationActions(onBack: {}, onHome: {}, onDownload: nil, onReport: nil)
        view.configure(actions: actions, visible: true, width: nil, height: 76, radius: 0)
        view.bind(PlayerDetailInlineNavigationOverlay(
            player: .shared, isActiveRoute: false,
            hasInlineExitChrome: { Issue.record("Inactive route read exit chrome"); return false },
            actions: actions
        ))
        #expect(view.measuredSize(proposedWidth: 320) == .zero)
        #expect(view.isHidden && view.accessibilityElementsHidden)
        #expect(view.hitTest(CGPoint(x: 34, y: 30), with: nil) == nil)
        view.detach()
    }

    @Test func lightLayoutAndFeather() {
        let size = PlayerDetailNavigationView.size(proposedWidth: 320, width: nil, height: 200)
        #expect(size == CGSize(width: 320, height: 76))
        let view = PlayerDetailNavigationView(frame: CGRect(origin: .zero, size: size))
        view.overrideUserInterfaceStyle = .light
        view.semanticContentAttribute = .forceLeftToRight
        let actions = PlayerPageNavigationActions(onBack: {}, onHome: {}, onDownload: nil, onReport: nil)
        view.configure(actions: actions, visible: true, width: nil, height: 200, radius: 12)
        view.layoutIfNeeded()
        #expect(view.measuredSize(proposedWidth: 320) == size)
        #expect(view.row.frame == CGRect(x: 12, y: 8, width: 94, height: 44))
        #expect(view.feather.frame == view.bounds)
        #expect(view.feather.cornerRadius == 12)
        #expect(!view.feather.isHidden)
        view.configure(actions: actions, visible: true, width: 180, height: 32, radius: 0)
        view.layoutIfNeeded()
        #expect(view.intrinsicContentSize == CGSize(width: 180, height: 52))
        #expect(view.feather.frame == CGRect(x: 0, y: 0, width: 180, height: 32))
        view.configure(actions: actions, visible: true, width: nil, height: nil, radius: 0)
        #expect(view.feather.isHidden)
        view.detach()
        #expect(view.intrinsicContentSize == .zero)
    }

    @Test func navigationAndPassThrough() throws {
        let view = PlayerDetailNavigationView(frame: CGRect(x: 0, y: 0, width: 320, height: 76))
        view.semanticContentAttribute = .forceLeftToRight
        var taps: [String] = []
        let actions = PlayerPageNavigationActions(onBack: { taps.append("back") },
                                                  onHome: { taps.append("home") },
                                                  onDownload: nil, onReport: nil)
        view.configure(actions: actions, visible: true, width: nil, height: 76, radius: 0)
        view.layoutIfNeeded()
        for x: CGFloat in [34, 84] {
            let button = try #require(view.hitTest(CGPoint(x: x, y: 30), with: nil) as? UIControl)
            button.sendActions(for: .touchUpInside)
        }
        #expect(taps == ["back", "home"])
        #expect(view.hitTest(CGPoint(x: 200, y: 30), with: nil) == nil)
        view.configure(actions: actions, visible: false, width: nil, height: 76, radius: 0)
        #expect(view.accessibilityElementsHidden)
        #expect(view.hitTest(CGPoint(x: 34, y: 30), with: nil) == nil)
    }
}
