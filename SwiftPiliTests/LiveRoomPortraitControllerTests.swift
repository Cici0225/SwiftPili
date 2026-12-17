import Foundation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Portrait live room overlay")
struct LiveRoomPortraitControllerTests {
    private typealias Controller = LiveRoomPortraitController

    private func mount(_ controller: Controller) async throws -> LiveRoomTestWindow {
        // Simulate focus and keyboard insets without taking first responder from the app.
        controller.input.field.isEnabled = false
        let fixture = try await LiveRoomTestWindow(controller)
        do {
            try #require(controller.chat.view.window === fixture.window)
            return fixture
        } catch {
            unmount(controller, from: fixture)
            throw error
        }
    }

    private func unmount(_ controller: Controller, from fixture: LiveRoomTestWindow) {
        controller.unbind()
        fixture.unmount()
    }

    private func render(_ controller: Controller, model: LiveRoomViewModel, draft: LiveDanmakuDraftModel,
                        room: Int = 7, height: CGFloat = 844, keyboard: CGFloat = 0,
                        input: Bool = true, transport: Bool = true, focused: Bool = false,
                        controls: Bool = true, playing: Bool = true,
                        safeArea: UIEdgeInsets = .zero,
                        onEvent: @escaping (String) -> Void = { _ in },
                        measured: @escaping (LivePortraitChromeHeights) -> Void = { _ in }) {
        let layout = LivePortraitSafeAreaLayout.resolve(isImmersivePortrait: true, topSafeAreaInset: 47,
            physicalBottomSafeAreaInset: 34, keyboardEffectiveBottomInset: keyboard)
        let config = Controller.Configuration(
            roomID: room, availability: .live, layout: layout, boxHeight: height, width: 390, safeArea: safeArea,
            hasInput: input, hasTransport: transport, focused: focused, playing: playing, showControls: controls,
            showNetworkSpeed: false, isPlayerOwner: true, accent: .systemPink, scale: 3, accessibilitySize: false, textScale: 1,
            reduceTransparency: true, reduceMotion: true
        )
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
        controller.bind(config, model: model, draft: draft, stats: PlaybackStats(), actions: .init(
            back: { onEvent("back") }, profile: { onEvent("profile:\($0)") },
            toggle: { onEvent("toggle") }, fullscreen: { onEvent("fullscreen") },
            focus: { onEvent("focus:\($0)") }, submit: { onEvent("submit") }, measured: measured
        ))
        controller.view.layoutIfNeeded()
    }

    private func roomInfo() throws -> LiveRoomInfo {
        let data = try JSONSerialization.data(withJSONObject: [
            "room_id": 7, "uid": 42, "title": "Live", "online": 123,
            "parent_area_name": "Games", "area_name": "Strategy",
        ])
        return try JSONDecoder().decode(LiveRoomInfo.self, from: data)
    }

    @Test func overlayRespectsAsymmetricHorizontalInsets() {
        let controller = Controller(), model = LiveRoomViewModel(), draft = LiveDanmakuDraftModel()
        defer { controller.unbind() }
        for left: CGFloat in [12, 42] {
            let right = 54 - left
            render(controller, model: model, draft: draft, safeArea: .init(top: 0, left: left, bottom: 0, right: right))
            #expect(controller.input.frame.minX == left)
            #expect(controller.input.frame.maxX == 390 - right)
            #expect(controller.chat.view.frame.minX == left)
            #expect(controller.chat.view.frame.maxX == 390 - right)
            #expect(controller.header.frame.minX == left + LivePortraitHeaderBudget.overlayHorizontalPadding)
            #expect(controller.transport.frame.maxX == 390 - right - 12)
        }
    }

    @Test func hostAndOverlayReserveTheSameSpaceWithoutPhantomRows() {
        let heights = LivePortraitChromeHeights(header: 70, transport: 48, input: 56)
        let layout = LivePortraitSafeAreaLayout.resolve(isImmersivePortrait: true, topSafeAreaInset: 47,
            physicalBottomSafeAreaInset: 34, keyboardEffectiveBottomInset: 310)
        for input in [true, false] {
            for transport in [true, false] {
                let metrics = heights.metrics(height: 640, layout: layout, hasInput: input, hasTransport: transport)
                let host = layout.hostChromeExtent(metrics: metrics, hasInput: input, hasTransport: transport)
                let reserved: CGFloat = (input ? 56 : 0) + (transport ? 48 : 0) + (input && transport ? 6 : 0)
                #expect(host.top == 129)
                #expect(host.bottom == 320 + reserved)
                #expect(metrics.chatHeight == 640 - host.top - host.bottom)
                #expect(host.bottomInterceptsTouches)
            }
        }
    }

    @Test func keyboardMovesComposerOnceAndPreservesChatAndDraft() async throws {
        let controller = Controller(), model = LiveRoomViewModel(), draft = LiveDanmakuDraftModel()
        let fixture = try await mount(controller)
        defer { unmount(controller, from: fixture) }
        model.roomInfo = try roomInfo()
        draft.text = "draft"
        render(controller, model: model, draft: draft)
        let field = controller.input.field
        let table = try #require(controller.chat.children.first as? LiveChatTableViewController)
        let previousBottom = controller.input.frame.maxY
        #expect(controller.chat.parent === controller)
        #expect(controller.header.frame.minY == 59 && controller.header.frame.minX == 12)
        #expect(previousBottom == 800)
        #expect(controller.transport.frame.maxY + 6 == controller.input.frame.minY)
        #expect(controller.chat.view.frame.maxY == controller.transport.frame.minY)
        render(controller, model: model, draft: draft, keyboard: 340, focused: true)
        let displacement = previousBottom - controller.input.frame.maxY
        #expect(abs(displacement - (340 - 34)) < 0.01)
        #expect(controller.chat.view.frame.minY >= controller.header.frame.maxY)
        render(controller, model: model, draft: draft, height: 568, keyboard: 390, focused: true)
        #expect(controller.chat.view.isHidden && controller.chat.view.frame.height == 0)
        #expect(controller.header.isHidden)
        #expect(controller.input.frame.maxY == 168)
        render(controller, model: model, draft: draft)
        #expect(!controller.header.isHidden && !controller.chat.view.isHidden && controller.chat.children.first === table)
        #expect(controller.input.field === field && field.text == "draft")
        #expect(controller.input.frame.maxY == previousBottom)
    }

    @Test func blankSpaceReachesPlayerExceptWhileEditingAndFadedChatStillScrolls() async throws {
        let controller = Controller(), model = LiveRoomViewModel(), draft = LiveDanmakuDraftModel()
        let fixture = try await mount(controller)
        defer { unmount(controller, from: fixture) }
        model.roomInfo = try roomInfo()
        render(controller, model: model, draft: draft)
        let stage = try #require(controller.viewIfLoaded)
        let gap = CGPoint(x: 195, y: controller.dismissArea.frame.midY)
        let bar = CGPoint(x: 195, y: controller.transport.frame.midY)
        let play = CGPoint(x: 34, y: controller.transport.frame.midY)
        #expect(stage.hitTest(gap, with: nil) == nil)
        #expect(stage.hitTest(bar, with: nil) == nil)
        #expect(stage.hitTest(play, with: nil) === controller.transport.playPause)
        #expect(stage.hitTest(CGPoint(x: 12, y: 835), with: nil) == nil)
        render(controller, model: model, draft: draft, controls: false)
        #expect(controller.header.alpha == 0 && controller.header.accessibilityElementsHidden)
        #expect(!controller.transport.isUserInteractionEnabled && controller.input.accessibilityElementsHidden)
        #expect(stage.hitTest(play, with: nil) == nil)
        #expect(abs(controller.chat.view.alpha - 0.60) < 0.001)
        let chatPoint = CGPoint(x: 195, y: controller.chat.view.frame.midY)
        #expect(stage.hitTest(chatPoint, with: nil) != nil)
        var events: [String] = []
        render(controller, model: model, draft: draft, focused: true, controls: false,
               onEvent: { events.append($0) })
        #expect(stage.hitTest(gap, with: nil) === controller.dismissArea)
        #expect(stage.hitTest(bar, with: nil) == nil)
        #expect(controller.chat.view.alpha == 1 && controller.input.alpha == 1)
        controller.dismissArea.sendActions(for: .touchUpInside)
        #expect(events == ["focus:false"])
    }

    @Test func pauseAndErrorsRevealControlsWhileLoginAndTransportRemainIndependent() async throws {
        let controller = Controller(), model = LiveRoomViewModel(), draft = LiveDanmakuDraftModel()
        let fixture = try await mount(controller)
        defer { unmount(controller, from: fixture) }
        render(controller, model: model, draft: draft, input: false, controls: false, playing: false)
        #expect(controller.overrideUserInterfaceStyle == .dark)
        #expect(controller.header.isHidden && controller.input.isHidden)
        #expect(controller.transport.alpha == 1 && controller.transport.frame.maxY == 800)
        model.error = "unavailable"
        render(controller, model: model, draft: draft, transport: false, controls: false)
        #expect(controller.transport.isHidden && controller.input.alpha == 1)
        #expect(controller.chat.view.frame.maxY == controller.input.frame.minY)
        render(controller, model: model, draft: draft, input: false, transport: false, focused: true)
        #expect(!controller.dismissArea.isUserInteractionEnabled)
        #expect(controller.chat.view.frame.maxY == 800)
    }

    @Test func onlyCurrentMeasurementsReachThePlayer() async throws {
        let controller = Controller(), model = LiveRoomViewModel(), draft = LiveDanmakuDraftModel()
        let fixture = try await mount(controller)
        defer { unmount(controller, from: fixture) }
        var updates: [LivePortraitChromeHeights] = []
        render(controller, model: model, draft: draft, measured: { updates.append($0) })
        let old = try #require(controller.measurementTask)
        render(controller, model: model, draft: draft, room: 8, input: false, measured: { updates.append($0) })
        #expect(old.isCancelled && updates.isEmpty)
        await old.value
        await controller.measurementTask?.value
        #expect(updates == [LivePortraitChromeHeights(header: 0, transport: controller.transport.frame.height, input: 0)])
        render(controller, model: model, draft: draft, room: 8, keyboard: 320, input: false,
               measured: { updates.append($0) })
        await controller.measurementTask?.value
        #expect(updates.count == 1)
        render(controller, model: model, draft: draft, room: 8, measured: { updates.append($0) })
        let retiring = try #require(controller.measurementTask)
        controller.unbind()
        await retiring.value
        #expect(retiring.isCancelled && updates.count == 1)
    }

    @Test func switchingRoomsRebindsActionsAndRetiresPinnedChatAndInput() async throws {
        let controller = Controller(), first = LiveRoomViewModel(), second = LiveRoomViewModel()
        let fixture = try await mount(controller)
        defer { unmount(controller, from: fixture) }
        let draft = LiveDanmakuDraftModel(), nextDraft = LiveDanmakuDraftModel()
        first.roomInfo = try roomInfo()
        let now = Date.now
        first.activeSuperChats = [.init(id: 1, uid: 15, uname: "Viewer", face: nil, message: "hello", price: 100,
            durationSeconds: 60, startedAt: now, expiresAt: now.addingTimeInterval(60),
            backgroundColorHex: nil, backgroundBottomColorHex: nil, medalName: nil, medalLevel: nil, medalColor: nil)]
        var events: [String] = []
        render(controller, model: first, draft: draft, onEvent: { events.append("old:\($0)") })
        let oldPill = try #require(controller.chat.strip.pills[1])
        oldPill.sendActions(for: .touchUpInside)
        controller.chat.strip.card.user.sendActions(for: .touchUpInside)
        controller.header.host.sendActions(for: .touchUpInside)
        controller.header.back.sendActions(for: .touchUpInside)
        nextDraft.text = "new draft"
        render(controller, model: second, draft: nextDraft, room: 8, onEvent: { events.append($0) })
        #expect(controller.chat.strip.pills.isEmpty && controller.chat.strip.expandedID == nil)
        oldPill.sendActions(for: .touchUpInside)
        controller.header.back.sendActions(for: .touchUpInside)
        controller.transport.playPause.sendActions(for: .touchUpInside)
        controller.transport.fullscreen.sendActions(for: .touchUpInside)
        controller.input.sendButton.sendActions(for: .touchUpInside)
        controller.unbind()
        controller.transport.playPause.sendActions(for: .touchUpInside)
        controller.input.sendButton.sendActions(for: .touchUpInside)
        controller.input.field.text = "stale"
        controller.input.field.sendActions(for: .editingChanged)
        #expect(nextDraft.text == "new draft" && draft.text.isEmpty)
        #expect(events == ["old:profile:15", "old:profile:42", "old:back", "toggle", "fullscreen", "submit"])
        #expect(!controller.view.isUserInteractionEnabled)
    }
}
