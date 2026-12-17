import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct InteractiveChoiceViewTests {
    @MainActor
    private final class Player: InteractiveChoicePlayer {
        let clock = PlaybackClockState()
        let session = PlayerSessionState()
        let routeOwnership = PlayerRouteOwnershipCoordinator()
        let chrome = PlayerChromeState()
        let videoResolution = "1920x1080"
        let danmakuPortraitHint: Bool? = nil
        let hasAnyActiveSubtitle = false
        let hasDualChoiceSubtitle = false
        let hasChoiceNotice = false
        let hasChoiceSponsorSkip = false
    }

    @Test func nativeEmbeddingFollowsContainerAndRetiresOnce() throws {
        let parent = UIViewController()
        let container = parent.view!
        container.frame = CGRect(x: 0, y: 0, width: 390, height: 220)
        let controller = InteractiveChoiceController(story: InteractiveVideoController())
        let player = Player()
        controller.update(player: player, ownerLease: nil, isOwner: false, isFullscreen: false,
                          isPortraitImmersive: false, isPlaybackEnded: false,
                          chromeInsets: .zero, reduceMotion: true)
        controller.embed(in: parent, container: container)
        controller.embed(in: parent, container: container)
        let choices = try #require(controller.view as? InteractiveChoiceView)
        #expect(parent.children.count == 1 && controller.parent === parent)
        #expect(choices.superview === container && choices.isHidden)
        container.frame.size = CGSize(width: 844, height: 390)
        container.layoutIfNeeded()
        #expect(choices.frame == container.bounds)
        controller.removeFromHost()
        controller.removeFromHost()
        controller.embed(in: parent, container: container)
        #expect(parent.children.isEmpty && choices.superview == nil)
        #expect(choices.onWindowChange == nil && choices.onChoice == nil && choices.onTree == nil)
    }

    @Test func controllerObservesHiddenPlaybackAndDropsRetiredMounts() async throws {
        let player = Player()
        let owner = player.routeOwnership.claimOwnership(owner: "interactive").lease
        player.session.currentAid = 42
        player.clock.duration = 10
        player.chrome.showControls = false
        let story = InteractiveVideoController()
        let question = SteinEdgeInfo.Question(id: 1, startTimeR: 1000, choices: [.init(id: 2, cid: 2, option: "Next")])
        story.configureSessionForTesting(aid: 42, cid: 1, ownerLease: owner,
                                         edge: .init(edgeId: 1, edges: .init(questions: [question])))
        defer { story.reset() }
        let controller = InteractiveChoiceController(story: story)
        let surface = InteractiveChoiceController.Surface(owner: owner, isOwner: true, fullscreen: false,
            immersive: false, ended: false, insets: .zero, reduceMotion: true)
        controller.configure(player: player, surface: surface)
        let view = try #require(controller.view as? InteractiveChoiceView)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 220))
        view.frame = window.bounds
        window.addSubview(view)
        #expect(view.isHidden)
        player.clock.mediaTime = 2
        for _ in 0..<12 where view.isHidden { await Task.yield() }
        #expect(story.activeQuestion == question)
        #expect(!view.isHidden && view.buttons.count == 1)
        view.removeFromSuperview()
        player.clock.mediaTime = 0
        await Task.yield()
        #expect(view.isHidden && story.activeQuestion == question)
        window.addSubview(view)
        for _ in 0..<12 where !view.isHidden { await Task.yield() }
        #expect(view.isHidden && story.activeQuestion == nil)
        player.chrome.showControls = true
        for _ in 0..<12 where view.isHidden { await Task.yield() }
        #expect(!view.isHidden)
        player.routeOwnership.claimOwnership(owner: "replacement")
        for _ in 0..<12 where !view.isHidden { await Task.yield() }
        #expect(view.isHidden)
        controller.detach()
        #expect(view.onWindowChange == nil && view.onTree == nil && view.onChoice == nil)
    }

    @Test(arguments: [true, false])
    func nativeTreeUsesSheetAndClosesOnFullscreenChange(reduceMotion: Bool) async throws {
        let player = Player()
        player.session.currentAid = 42
        let owner = player.routeOwnership.claimOwnership(owner: "tree").lease
        let story = InteractiveVideoController()
        story.configureSessionForTesting(aid: 42, cid: 1, ownerLease: owner, edge: .init(edgeId: 1))
        let controller = InteractiveChoiceController(story: story)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        defer {
            controller.detach()
            window.isHidden = true
            window.rootViewController = nil
            story.reset()
        }
        controller.configure(player: player, surface: .init(owner: owner, isOwner: true, fullscreen: false,
            immersive: false, ended: false, insets: .zero, reduceMotion: reduceMotion))
        let root = try #require(controller.view as? InteractiveChoiceView)
        let button = try #require(root.subviews.first { $0.accessibilityIdentifier == "player.storyTreeButton" } as? UIButton)
        button.sendActions(for: .touchUpInside)
        let navigation = try #require(controller.presentedViewController as? UINavigationController)
        let tree = try #require(navigation.viewControllers.first as? InteractiveStoryTreeController)
        #expect(navigation.sheetPresentationController?.detents.map(\.identifier) == [.medium, .large])
        #expect(navigation.sheetPresentationController?.prefersGrabberVisible == true)
        button.sendActions(for: .touchUpInside)
        #expect(controller.presentedViewController === navigation)
        player.chrome.isFullscreen = true
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while controller.presentedViewController != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.presentedViewController == nil)
        #expect(navigation.presentingViewController == nil)
        #expect(tree.onDismiss == nil)
    }

    private func display(count: Int, canvas: Bool = false, generation: UInt64 = 1) -> InteractiveChoiceDisplay {
        let choices = (1...count).map {
            SteinEdgeInfo.Choice(id: $0, cid: $0, option: "Next", x: canvas ? 1910 : nil, y: canvas ? 400 : nil)
        }
        let question = SteinEdgeInfo.Question(id: 1, type: canvas ? 2 : 1, title: "Which?", choices: choices)
        return .init(generation: generation, edgeID: 1, question: question, choices: choices,
                     variables: [.init(id: "hp", name: "HP", value: 1)], countdown: true, awaitingEnd: true,
                     canvas: CGSize(width: 1920, height: 1080), scaleMode: .fit, resolution: "1920x1080",
                     portrait: false, portraitHint: nil, fullscreen: false, immersive: false,
                     layout: .init(pillTopPadding: 54, pillTrailingPadding: 12, stackedLeadingPadding: 16,
                                   stackedTrailingPadding: 16, stackedBottomPadding: 66))
    }

    @Test func compactStackLeavesTreeAccessibleAndReleasesGapsAfterResize() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        view.configure(display(count: 6), progress: 1, remaining: 3, reduceMotion: true)
        view.layoutIfNeeded()
        let tree = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.storyTreeButton" })
        let header = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.interactiveQuestion" })
        let first = try #require(view.buttons.first)
        let scroll = try #require(first.superview as? UIScrollView)
        #expect(!scroll.frame.intersects(tree.frame))
        #expect(!header.frame.intersects(tree.frame))
        #expect(view.hitTest(tree.center, with: nil) === tree)
        #expect(view.hitTest(header.center, with: nil) == nil)
        #expect(scroll.isScrollEnabled && scroll.touchesShouldCancel(in: first))
        scroll.contentOffset.y = scroll.contentSize.height - scroll.bounds.height
        view.frame.size = CGSize(width: 480, height: 640)
        view.layoutIfNeeded()
        #expect(!scroll.isScrollEnabled && scroll.contentOffset == .zero)
        #expect(scroll.frame.maxY == view.bounds.maxY - 66)
        let point = scroll.convert(first.center, to: view)
        #expect(view.hitTest(point, with: nil) === first)
        let gap = CGPoint(x: scroll.frame.midX, y: point.y)
        #expect(!view.point(inside: gap, with: nil))
        #expect(view.hitTest(gap, with: nil) == nil)
    }

    @Test func canvasAvoidsAccessoriesAndLeavesThePictureInteractive() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        view.configure(display(count: 1, canvas: true), progress: 1, remaining: 3, reduceMotion: true)
        view.layoutIfNeeded()
        let tree = try #require(view.subviews.first { $0.accessibilityIdentifier == "player.storyTreeButton" })
        let button = try #require(view.buttons.first)
        let frame = button.convert(button.bounds, to: view)
        #expect(view.bounds.contains(frame))
        #expect(!frame.intersects(tree.frame))
        #expect(view.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil) === button)
        #expect(view.hitTest(CGPoint(x: 10, y: 120), with: nil) == nil)
    }

    @Test func boundActionsRejectHiddenOffWindowAndReplacedOwners() throws {
        let view = InteractiveChoiceView(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        let window = UIWindow(frame: view.bounds)
        let ownership = PlayerRouteOwnershipCoordinator()
        let owner = ownership.claimOwnership(owner: "story").lease
        let session = PlayerSessionState()
        session.currentAid = 42
        let story = InteractiveVideoController()
        story.configureSessionForTesting(aid: 42, cid: 1, ownerLease: owner, edge: .init(edgeId: 1))
        defer { story.reset() }
        view.bindPlayback(clock: PlaybackClockState(), session: session, ownership: ownership, owner: owner, story: story)
        view.configure(display(count: 1, generation: story.sessionGeneration), progress: 1, remaining: 3, reduceMotion: true)
        let first = try #require(view.buttons.first)
        var calls = 0
        view.onChoice = { _ in calls += 1 }
        first.sendActions(for: .touchUpInside)
        window.addSubview(view)
        first.sendActions(for: .touchUpInside)
        #expect(calls == 1)
        view.isHidden = true
        first.sendActions(for: .touchUpInside)
        view.isHidden = false
        ownership.claimOwnership(owner: "other")
        first.sendActions(for: .touchUpInside)
        view.unbindPlayback()
        first.sendActions(for: .touchUpInside)
        #expect(calls == 1)
    }
}
