import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Danmaku action popover")
struct DanmakuPopoverTests {
    private func selection(liked: Bool = false, likeEnabled: Bool = true, canBlock: Bool = true,
                           canReport: Bool = true, text: String = "Preview") -> DanmakuPopoverSelection {
        let elem = DanmakuElem(id: 42, progress: 5, mode: 1, fontSize: 25, color: 0xFF_FF_FF,
                               midHash: "hash", content: "raw", idStr: "42")
        let bullet = HitDanmakuBullet(elem: elem, displayText: text,
                                      anchorRectInOverlay: CGRect(x: 120, y: 148, width: 90, height: 22))
        return DanmakuPopoverSelection(bullet: bullet, cid: 7, mode: .vod, liked: liked, likeEnabled: likeEnabled,
                                        blockSenderEnabled: canBlock, canReport: canReport)
    }

    private func render(_ view: DanmakuPopoverView, _ display: DanmakuPopoverDisplay) {
        view.configure(display, accent: .systemPink, reduceTransparency: true, reduceMotion: false, animated: false)
        view.layoutIfNeeded()
    }

    @Test func detachRestoresPassThroughWithoutDispatchingDismiss() {
        let view = DanmakuPopoverView(frame: CGRect(x: 0, y: 0, width: 375, height: 211))
        var actions: [DanmakuPopoverAction] = []
        view.onAction = { actions.append($0) }
        render(view, DanmakuPopoverDisplay(selection: selection()))
        #expect(view.isUserInteractionEnabled)
        view.detach()
        #expect(view.hitTest(CGPoint(x: 10, y: 10), with: nil) == nil)
        #expect(view.card == nil)
        #expect(actions.isEmpty)
    }

    @Test func toastAlonePassesThroughAndHighlightHitsDismissTarget() throws {
        let view = DanmakuPopoverView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        var display = DanmakuPopoverDisplay(message: "Copied")
        render(view, display)
        let toast = try #require(view.toast)
        #expect(view.hitTest(toast.center, with: nil) == nil)
        display.selection = selection()
        display.topSafeInset = 47
        render(view, display)
        let card = try #require(view.card)
        #expect(view.highlight.frame == CGRect(x: 116, y: 192, width: 98, height: 28))
        #expect(view.hitTest(view.highlight.center, with: nil) === view.scrim)
        #expect(view.hitTest(toast.center, with: nil) === view.scrim)
        let copyCenter = card.convert(card.copyButton.center, to: view)
        #expect(view.hitTest(copyCenter, with: nil) === card.copyButton)
        let closeEdge = card.convert(CGPoint(x: card.closeButton.center.x, y: -1), to: view)
        #expect(view.hitTest(closeEdge, with: nil) === card.closeButton)
        display.selection = nil
        render(view, display)
        #expect(view.card == nil)
        #expect(view.toast === toast)
        #expect(view.hitTest(copyCenter, with: nil) == nil)
        display.message = nil
        render(view, display)
        #expect(view.toast == nil)
        #expect(toast.superview == nil)
    }

    @Test func permissionsAndReportSubmenuRefreshInPlace() throws {
        let view = DanmakuPopoverView(frame: CGRect(x: 0, y: 0, width: 375, height: 211))
        render(view, .init(selection: selection(likeEnabled: false, canBlock: false, canReport: false)))
        let card = try #require(view.card)
        #expect(card.preview.text == "Preview")
        #expect(!card.likeButton.isEnabled)
        #expect(!card.blockButton.isEnabled)
        #expect(card.copyButton.isEnabled)
        #expect(card.moreButton.showsMenuAsPrimaryAction)
        let menu = try #require(card.moreButton.menu)
        #expect(menu.children.map(\.title) == [String(localized: "Block This Danmaku Text")])

        render(view, .init(selection: selection(liked: true)))
        #expect(view.card === card)
        #expect(card.likeButton.isEnabled)
        #expect(card.likeButton.accessibilityLabel == String(localized: "Liked"))
        #expect(card.likeButton.accessibilityTraits.contains(.selected))
        #expect(card.blockButton.isEnabled)
        let report = try #require(card.moreButton.menu?.children.last as? UIMenu)
        #expect(report.title == String(localized: "Report"))
        #expect(report.children.map(\.title) == [String(localized: "Spoiler"), String(localized: "Spam / Ad"),
                                                String(localized: "Abuse"), String(localized: "Off-topic")])
        #expect(DanmakuReportReason.allCases.map(\.rawValue) == [8, 6, 4, 10])
        render(view, .init(selection: selection(liked: false, likeEnabled: false)))
        #expect(card.likeButton.accessibilityLabel == String(localized: "+1"))
        #expect(!card.likeButton.accessibilityTraits.contains(.selected))
        #expect(!card.likeButton.isEnabled)
        #expect(card.moreButton.menu?.children.count == 2)
    }

    @Test func repeatedUpdatesKeepOneActionPerTapAndDetachDismissedCard() throws {
        let view = DanmakuPopoverView(frame: CGRect(x: 0, y: 0, width: 375, height: 211))
        var actions: [DanmakuPopoverAction] = []
        view.onAction = { actions.append($0) }
        for _ in 0..<3 { render(view, .init(selection: selection())) }
        let card = try #require(view.card)
        card.likeButton.sendActions(for: .touchUpInside)
        card.copyButton.sendActions(for: .touchUpInside)
        card.blockButton.sendActions(for: .touchUpInside)
        card.moreButton.sendActions(for: .menuActionTriggered)
        card.closeButton.sendActions(for: .touchUpInside)
        #expect(view.scrim.accessibilityActivate())
        render(view, .init())
        #expect(!view.scrim.accessibilityActivate())
        card.copyButton.sendActions(for: .touchUpInside)
        #expect(actions == [.like, .copy, .blockSender, .openMenu, .dismiss, .dismiss])
    }

    @Test func compactCardAndToastReflowAfterRotation() throws {
        let view = DanmakuPopoverView(frame: CGRect(x: 0, y: 0, width: 375, height: 211))
        var display = DanmakuPopoverDisplay(selection: selection(text: String(repeating: "long preview ", count: 40)),
                                            message: "Warning", isError: true, showsControls: true)
        render(view, display)
        let card = try #require(view.card)
        let toast = try #require(view.toast)
        #expect(card.frame.width == 316)
        #expect(card.frame.maxY <= 155)
        #expect(card.preview.frame.maxY < card.likeButton.frame.minY)
        #expect(card.moreButton.bounds.size == CGSize(width: 44, height: 44))
        #expect(toast.frame.maxY == 153)
        view.frame.size = CGSize(width: 320, height: 640)
        display.chromeInsets = .init(top: 32, bottom: 20, horizontal: 16)
        display.isPortraitImmersive = true
        display.message = "Success"
        display.isError = false
        render(view, display)
        #expect(card.frame.width == 264)
        #expect(card.frame.minX >= 28)
        #expect(toast.frame.maxY == 526)
        #expect(toast.label.text == "Success")
        view.frame.size.height = 200
        view.layoutIfNeeded()
        #expect(toast.frame.maxY == 116)
    }
}
