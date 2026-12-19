import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct CommentPresentationTests {
    @Test func simultaneousHeightChangesOnlyReflowOncePerList() async throws {
        final class Spy: UICollectionView, UICollectionViewDataSource {
            var updates = 0
            override func performBatchUpdates(_ updates: (() -> Void)?, completion: ((Bool) -> Void)? = nil) {
                self.updates += 1
                completion?(true)
            }
            func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 0 }
            func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
                fatalError()
            }
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let lists = (0..<2).map { _ in Spy(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout()) }
        for list in lists {
            list.dataSource = list
            root.view.addSubview(list)
            for _ in 0..<10 { CommentRowRelayout.schedule(list) }
        }
        await withCheckedContinuation { continuation in scheduleMainRunloopTurn { continuation.resume() } }
        #expect(lists.allSatisfy { $0.updates == 1 })
    }

    @Test func leadingEdgeDistinguishesZoomAndPanInBothDirections() {
        for rtl in [false, true] {
            func accepts(_ gesture: CommentPresentationPop, inset: CGFloat, speed: CGFloat = 100) -> Bool {
                gesture.startsAtLeadingEdge(
                    x: rtl ? 390 - inset : inset, width: 390, isRTL: rtl,
                    velocityX: rtl ? -speed : speed, velocityY: -50
                )
            }
            #expect(accepts(.zoom, inset: 36))
            #expect(!accepts(.zoom, inset: 40))
            #expect(accepts(.pan, inset: 40))
            #expect(!accepts(.pan, inset: 41))
            #expect(!accepts(.pan, inset: 5, speed: 50))
            #expect(!accepts(.pan, inset: 5, speed: -100))
        }
    }

    @Test func embeddedPopRequiresAnEndedSwipeWithEnoughTravelOrMomentum() {
        #expect(!CommentPresentationPop.shouldFinish(state: .cancelled, progress: 1, velocity: 1000))
        #expect(!CommentPresentationPop.shouldFinish(state: .failed, progress: 1, velocity: 1000))
        #expect(!CommentPresentationPop.shouldFinish(state: .ended, progress: 0.07, velocity: 1000))
        #expect(CommentPresentationPop.shouldFinish(state: .ended, progress: 0.08, velocity: 500))
        #expect(!CommentPresentationPop.shouldFinish(state: .ended, progress: 0.39, velocity: 499))
        #expect(CommentPresentationPop.shouldFinish(state: .ended, progress: 0.4, velocity: 0))
        #expect(!CommentPresentationPop.shouldFinish(state: .ended, progress: 0.4, velocity: -500))
    }

    @Test func ordinaryDrawerDismantleDropsPendingActionAndRestoresPassthrough() throws {
        let host = CommentDrawerViewController()
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let drawer = CommentZoomPresentation()
        drawer.isPresented = true
        var events: [String] = []
        let root = CommentReplyRoot(config: .init(), linksCurrent: { true })
        let content = CommentReplyContent(presentation: .init(), root: root, destination: nil, onDismissed: {})
        host.update(.init(presentation: drawer, isPresented: true, allowsInteractiveDismissal: true,
                          reducesMotion: true, interfaceStyle: .light, onPresentationChanged: { _ in },
                          onDismissed: { events.append("closed") }),
                    stack: .init(content: content, reducesMotion: true, environment: .init(),
                                 parentLink: nil, defersLinks: false, threadLinks: .init()))
        let nav = try #require(host.children.first as? CommentReplyNavigationController)
        #expect(nav.view.backgroundColor == UIColor.secondarySystemGroupedBackground)
        #expect(host.view.subviews.first?.isUserInteractionEnabled == false)
        drawer.dismissThenPerform { events.append("stale") }
        CommentPresentationBridge<CommentDrawerViewController>.dismantleUIViewController(host, coordinator: ())
        #expect(host.children.isEmpty && nav.parent == nil)
        #expect(host.view.hitTest(CGPoint(x: 40, y: 80), with: nil) == nil)
        drawer.dismissThenPerform { events.append("detached") }
        #expect(events == ["detached"])
    }

    @Test func portraitCanMountLateBelowGrabberAndDetachWithoutDismissing() throws {
        let host = PortraitCommentsDrawerViewController()
        let drawer = PortraitCommentsDrawerController()
        var dismissals = 0
        let config = PortraitCommentsDrawerConfiguration(
            isPresented: true, contentKey: 10, interfaceStyle: .dark, reducesMotion: true,
            drawerController: drawer, allowsInteractiveDismissal: false,
            onRequestBindingDismiss: { dismissals += 1 }, onDismissed: { dismissals += 1 }
        )
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        host.update(config, stack: nil)
        #expect(drawer.isPresented && host.children.isEmpty)
        let scrim = try #require(host.view.subviews.compactMap { $0 as? UIButton }.first)
        scrim.sendActions(for: .touchUpInside)
        #expect(!scrim.isAccessibilityElement && dismissals == 0)

        let root = CommentReplyRoot(config: .init(), linksCurrent: { true })
        let content = CommentReplyContent(presentation: .init(), root: root, destination: nil,
                                          ownsKeyboardSafeArea: false, allowsEmbeddedInteractivePop: true,
                                          onDismissed: {})
        host.update(config, stack: .init(content: content, reducesMotion: true, environment: .init(),
                                         parentLink: nil, defersLinks: false, threadLinks: .init()))
        let nav = try #require(host.children.first as? CommentReplyNavigationController)
        let container = try #require(nav.view.superview)
        #expect(container.subviews.first === nav.view && container.subviews.last !== nav.view)
        #expect(nav.overrideUserInterfaceStyle == .dark && !nav.allowsInteractivePop)
        CommentPresentationBridge<PortraitCommentsDrawerViewController>.dismantleUIViewController(host, coordinator: ())
        drawer.dismiss()
        #expect(nav.parent == nil && nav.view.superview == nil && nav.delegate == nil)
        #expect(dismissals == 0)
    }

    @Test func reapplyingStackRefreshesEnvironmentAndRetiringInvalidatesRootLinks() throws {
        let nav = CommentReplyNavigationController()
        let app = AppCoordinator(playbackHookProvider: { nil })
        let parent = ContentLinkLifetime()
        let intent = CommentZoomPresentation()
        var opens = 0
        var received = CommentFeedEnvironment()
        let root = CommentReplyRoot(make: { CommentFeedPageController() }, linksCurrent: { true }) { _, env in
            received = env
        }
        let content = CommentReplyContent(presentation: intent, root: root, destination: nil, onDismissed: {})
        let links = ContentLinkLifetime()
        func apply(_ style: UIUserInterfaceStyle) {
            let env = CommentFeedEnvironment(snapshot: .init(colorScheme: style, layoutDirection: .rightToLeft),
                                             coordinator: app, openURL: { _ in opens += 1 })
            nav.apply(.init(content: content, reducesMotion: false, environment: env,
                            parentLink: parent.capture(), defersLinks: true, threadLinks: links))
        }
        let url = try #require(URL(string: "https://www.bilibili.com/video/av123"))
        apply(.light)
        let page = try #require(nav.topViewController)
        let oldLink = try #require(received.openURL)
        oldLink(url)
        parent.invalidate()
        apply(.dark)
        #expect(nav.topViewController === page && page.overrideUserInterfaceStyle == .dark)
        #expect(received.snapshot.layoutDirection == .rightToLeft && received.coordinator === app)
        oldLink(url)
        #expect(opens == 1)
        let freshLink = try #require(received.openURL)
        freshLink(url)
        CommentPresentationBridge<CommentReplyNavigationController>.dismantleUIViewController(nav, coordinator: ())
        freshLink(url)
        #expect(opens == 2)
    }
}
