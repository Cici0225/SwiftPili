import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Moment bottom dock")
struct MomentBottomDockTests {
    private func prompt(loggedIn: Bool = true, canComment: Bool = true, text: String = "",
                        pictures: Bool = false, reply: String? = nil) -> MomentDockPrompt {
        MomentDockPrompt(loggedIn: loggedIn, canComment: canComment, draft: text,
                         hasPictures: pictures, replyName: reply)
    }

    @Test("Guest and closed states hide drafts but only the guest can open login")
    func availability() {
        let guest = prompt(loggedIn: false, canComment: false, text: "private")
        #expect(guest.enabled && !guest.showsDraft)
        #expect(guest.text == String(localized: "Sign in to comment..."))
        let closed = prompt(canComment: false, text: "private")
        #expect(!closed.enabled && !closed.showsDraft)
        #expect(closed.text == String(localized: "Comments are turned off"))
    }

    @Test("Text, image and reply previews take priority in that order")
    func draftPriority() {
        #expect(prompt(text: "  draft\n", pictures: true, reply: "A").text == "draft")
        #expect(prompt(text: " \n", pictures: true, reply: "A").text == String(localized: "[Image draft]"))
        #expect(prompt(reply: "A").text == CommentComposerBar.replyPlaceholder(to: "A"))
        #expect(prompt(reply: "A").showsDraft)
        #expect(!prompt(text: "\n").showsDraft)
    }

    private func configure(_ view: MomentBottomDockView, count: Int = 0, liked: Bool = false,
                           expanded: Bool = false, enabled: Bool = true, tap: @escaping (String) -> Void = { _ in }) {
        let content = MomentBottomDockView.Content(
            prompt: prompt(canComment: enabled, text: "Hello SwiftPili"), forwards: count, likes: count, liked: liked,
            onInput: { tap("input") }, onRepost: { tap("repost") }, onLike: { tap("like") }
        )
        let config = CommentComposerPanelConfiguration(
            text: "Hello SwiftPili", pictures: [], placeholder: "", replyBanner: nil, isSending: false,
            sendError: nil, sendFeedback: nil, cooldownDeadline: nil, focusCommand: nil,
            autoFocusOnAppear: false, reduceTransparency: false, uploadScope: nil,
            isInteractionCurrent: { expanded }, savedSelection: nil, readPictures: { [] },
            onTextChange: { _ in }, onPicturesChange: { _ in }, onSelectionChange: { _ in },
            onCancelReply: nil, onCollapse: { tap("collapse") }, onSend: {}, onCheckDelivery: nil
        )
        view.apply(content, composer: config, expanded: expanded, style: .light, reduceMotion: true)
    }

    @Test("Reconfiguration replaces actions and resets disabled, selected and zero-count states")
    func actions() {
        let dock = MomentBottomDockView(frame: CGRect(x: 0, y: 0, width: 390, height: 55))
        defer { dock.tearDown() }
        var calls = [String]()
        configure(dock, count: 432, liked: true, enabled: false) { _ in calls.append("old") }
        #expect(!dock.input.isEnabled)
        #expect(dock.like.accessibilityTraits.contains(.selected))
        #expect(dock.like.accessibilityValue == FormatUtils.viewCount(432))
        #expect(dock.like.configuration?.attributedTitle == nil && dock.repost.configuration?.attributedTitle == nil)
        configure(dock) { calls.append($0) }
        #expect(dock.input.isEnabled)
        #expect(!dock.like.accessibilityTraits.contains(.selected))
        #expect(dock.like.configuration?.attributedTitle == nil)
        for button in [dock.input, dock.repost, dock.like] { button.sendActions(for: .touchUpInside) }
        #expect(calls == ["input", "repost", "like"])
    }

    @Test("Collapsed dock passes list touches through and keeps buttons above the home indicator")
    func hitTesting() throws {
        let dock = MomentBottomDockView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        defer { dock.tearDown() }
        dock.bottomInset = 34
        configure(dock)
        let bar = try #require(dock.input.superview)
        let listPoint = CGPoint(x: 160, y: bar.frame.minY - 1)
        #expect(dock.hitTest(listPoint, with: nil) == nil)
        #expect(dock.input.convert(dock.input.bounds, to: dock).maxY <= 766)
        #expect(dock.hitTest(dock.convert(dock.like.center, from: bar), with: nil) === dock.like)
        #expect(dock.point(inside: CGPoint(x: 160, y: 799), with: nil))
        configure(dock, expanded: true)
        #expect(dock.hitTest(listPoint, with: nil) != nil)
        #expect(!dock.point(inside: CGPoint(x: -1, y: 20), with: nil))
        configure(dock)
        #expect(dock.hitTest(listPoint, with: nil) == nil)
    }

    @Test("Expansion reuses the panel, hides bar actions and detaches on teardown")
    func panelLifecycle() throws {
        let dock = MomentBottomDockView(frame: CGRect(x: 0, y: 0, width: 340, height: 640))
        configure(dock)
        let slot = try #require(dock.panel.dockSlot)
        var calls = [String]()
        configure(dock, expanded: true) { calls.append($0) }
        #expect(slot.panel === dock.panel)
        #expect(dock.like.superview?.accessibilityElementsHidden == true)
        dock.panel.requestCollapseFromOverlay()
        #expect(calls == ["collapse"])
        configure(dock)
        #expect(dock.like.superview?.accessibilityElementsHidden == false)
        #expect(slot.panel === dock.panel)
        dock.tearDown()
        #expect(slot.panel == nil)
    }

    @Test("Small screens, split columns and wide pages retain distinct actions at large type")
    func layout() throws {
        #expect(MomentBottomDockView.height(for: .large) == 55)
        #expect(MomentBottomDockView.height(for: .accessibilityExtraExtraExtraLarge) > 55)
        for width: CGFloat in [320, 340, 390, 1024] {
            let dock = MomentBottomDockView()
            defer { dock.tearDown() }
            let category: UIContentSizeCategory = width == 320 ? .accessibilityExtraExtraExtraLarge : .large
            dock.traitOverrides.preferredContentSizeCategory = category
            dock.overrideUserInterfaceStyle = width == 340 ? .dark : .light
            dock.frame = CGRect(x: 0, y: 0, width: width, height: MomentBottomDockView.height(for: category))
            configure(dock, count: 789_123, liked: true)
            #expect(dock.input.frame.width >= 108)
            #expect(dock.like.frame.width >= 44 && dock.repost.frame.width >= 44)
            #expect(!dock.input.frame.intersects(dock.repost.frame))
            #expect(!dock.repost.frame.intersects(dock.like.frame))
            #expect(dock.like.frame.maxX - dock.input.frame.minX == min(width - 32, ReadableWidth.feed))
            #expect(dock.like.accessibilityValue == FormatUtils.viewCount(789_123))
            let image = UIGraphicsImageRenderer(bounds: dock.bounds).image { dock.layer.render(in: $0.cgContext) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("moment-\(Int(width)).png")
            try image.pngData()?.write(to: url)
            print("Dock render: \(url.path)")
        }
    }
}
