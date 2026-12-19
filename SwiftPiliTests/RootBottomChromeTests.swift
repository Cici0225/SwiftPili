import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct RootBottomChromeTests {
    @MainActor @Observable
    fileprivate final class Downloads {
        var active: [DownloadManager.ActiveDownload] = []
    }

    @Test func legacyOverlayTracksTabBarInsteadOfAssumingPortraitHeight() {
        let safe = CGRect(x: 0, y: 44, width: 390, height: 766)
        func inset(_ bar: CGRect) -> CGFloat {
            NativeTabAccessoryDriver.overlayInset(safe: safe, bar: bar, fallback: 58)
        }
        #expect(inset(CGRect(x: 0, y: 761, width: 390, height: 83)) == 58)
        #expect(inset(CGRect(x: 0, y: 778, width: 390, height: 66)) == 41)
        #expect(inset(CGRect(x: 0, y: 0, width: 390, height: 50)) == 16)
        #expect(inset(.null) == 16)
        #expect(inset(CGRect(x: 0, y: 850, width: 390, height: 50)) == 16)
    }

    private func content(_ tabs: UITabBarController) -> RootBottomContainer? {
        if #available(iOS 26.0, *) {
            return tabs.bottomAccessory?.contentView as? RootBottomContainer
        }
        return tabs.view.subviews.compactMap { $0 as? RootBottomContainer }.first
    }

    @Test func legacyOverlayMountsOnceAcrossTraitChangesAndDetaches() throws {
        let downloads = Downloads()
        downloads.active = [task("a", .downloadingVideo)]
        let driver = NativeTabAccessoryDriver(allowsNativeAccessory: false, active: { downloads.active })
        defer { driver.detach() }
        let tabs = UITabBarController()
        tabs.loadViewIfNeeded()
        let session = AppSceneSession()
        for size in [UIUserInterfaceSizeClass.compact, .regular, .compact] {
            tabs.traitOverrides.horizontalSizeClass = size
            tabs.view.updateTraitsIfNeeded()
            driver.update(on: tabs, session: session, account: 1, motion: .current)
            let overlays = tabs.view.subviews.compactMap { $0 as? RootBottomContainer }
            #expect(overlays.count == 1)
            let overlay = try #require(overlays.first)
            let anchors = tabs.view.constraints.filter {
                ($0.firstItem as? UIView) === overlay && $0.firstAttribute == .bottom && $0.isActive
            }
            #expect(anchors.count == 1)
            #expect(descendants(UIProgressView.self, in: overlay).first?.progress == 0.25)
        }
        driver.detach()
        #expect(tabs.view.subviews.allSatisfy { !($0 is RootBottomContainer) })
    }

    @Test func driverObservesProgressAndRemovesFinishedContent() async throws {
        let downloads = Downloads()
        let driver = NativeTabAccessoryDriver(active: { downloads.active })
        let tabs = UITabBarController()
        let session = AppSceneSession()
        let motion = AppMotionPreferences(reduceMotion: true, prefersCrossFade: false)
        driver.update(on: tabs, session: session, account: 1, motion: motion)
        #expect(content(tabs) == nil)
        downloads.active = [task("a", .downloadingVideo)]
        for _ in 0..<100 where content(tabs) == nil { await Task.yield() }
        let view = try #require(content(tabs))
        func displays(_ value: Double) -> Bool {
            let labels = descendants(UILabel.self, in: view)
            guard labels.contains(where: { !$0.isHidden && $0.text == downloadPercentText(value) }) else { return false }
            if #available(iOS 26.0, *) { return true }
            return descendants(UIProgressView.self, in: view).first?.progress == Float(value)
        }
        #expect(displays(0.25))
        downloads.active[0].fraction = 0.75
        for _ in 0..<100 where !displays(0.75) { await Task.yield() }
        #expect(content(tabs) === view && displays(0.75))
        downloads.active = []
        for _ in 0..<100 where content(tabs) != nil { await Task.yield() }
        #expect(content(tabs) == nil)
    }

    @Test func driverMovesBetweenControllersAndInvalidatesPendingRefresh() async throws {
        let downloads = Downloads()
        downloads.active = [task("a", .downloadingVideo)]
        let driver = NativeTabAccessoryDriver(active: { downloads.active })
        let first = UITabBarController()
        let second = UITabBarController()
        let session = AppSceneSession()
        driver.update(on: first, session: session, account: 1, motion: .current)
        let old = try #require(content(first))
        driver.update(on: second, session: session, account: 1, motion: .current)
        #expect(content(first) == nil && old.subviews.isEmpty)
        #expect(content(second) != nil)
        downloads.active[0].fraction = 0.5
        driver.detach()
        driver.detach()
        await Task.yield()
        #expect(content(second) == nil)
    }

    private func task(_ id: String, _ phase: DownloadManager.ActiveDownload.Phase,
                      title: String = "  Sample  ") -> DownloadManager.ActiveDownload {
        .init(id: id, aid: 1, bvid: "BV1", cid: 2, title: title, coverURL: "", ownerName: "",
              durationSeconds: 30, qualityCode: 80, qualityLabel: "1080P", bytesTransferred: 256,
              expectedBytes: 1024, fraction: 0.25, speedBytesPerSecond: 1024,
              fractionIsEstimated: false, phase: phase)
    }

    private func descendants<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.compactMap { $0 as? T } + view.subviews.flatMap { descendants(type, in: $0) }
    }

    private func layout(_ view: UIView, width: CGFloat = 340) {
        let height = view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        view.frame = CGRect(x: 0, y: 0, width: width, height: ceil(height))
        view.layoutIfNeeded()
    }

    @Test func runningTaskWinsAndCollapseFollowsIdentity() throws {
        let queued = task("a", .queued)
        let running = task("b", .downloadingVideo)
        let inactive = [task("c", .paused), task("d", .failed("error"))]
        #expect(DownloadCapsuleSelection(active: inactive) == nil)
        let selection = try #require(DownloadCapsuleSelection(active: inactive + [queued, running]))
        #expect(selection.activeIDs == ["a", "b"])
        #expect(selection.item.id == "b")
        #expect(selection.accessibilityLabel.hasPrefix("Sample, "))
        #expect(selection.accessibilityLabel.contains(downloadPercentText(0.25)))
        var state = DownloadCapsuleCollapseState()
        state.setCollapsed(true, for: "b")
        state.purge(activeIDs: selection.activeIDs)
        #expect(state.isCollapsed("b") && !state.isCollapsed("a"))
        let next = try #require(DownloadCapsuleSelection(active: [queued]))
        #expect(next.item.id == "a" && next.item.capsuleBarFraction == nil)
        state.purge(activeIDs: next.activeIDs)
        #expect(!state.isCollapsed("b"))
    }

    @Test func clipboardActionsAreSeparateAndReplaced() throws {
        let banner = ClipboardLinkBanner(showsSurface: true)
        var actions: [String] = []
        banner.configure(target: .video, accent: .blue, open: { actions.append("old") }, dismiss: {})
        layout(banner)
        let buttons = descendants(RootBottomButton.self, in: banner)
        let dismiss = try #require(buttons.first { $0.accessibilityLabel == String(localized: "Dismiss") })
        let open = try #require(buttons.first { $0 !== dismiss })
        banner.configure(target: .article, accent: .orange, open: { actions.append("open") },
                         dismiss: { actions.append("dismiss") })
        layout(banner, width: 280)
        #expect(descendants(UILabel.self, in: banner).contains { $0.text == String(localized: "Article from your clipboard") })
        #expect(banner.subviews.contains { $0 is UIVisualEffectView })
        for button in [open, dismiss] {
            let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: banner)
            #expect(banner.hitTest(point, with: nil) === button)
            button.sendActions(for: .touchUpInside)
        }
        #expect(actions == ["open", "dismiss"])
    }

    @Test func containerOwnsCollapseAndIgnoresDetachedActions() throws {
        let view = RootBottomContainer()
        let selection = try #require(DownloadCapsuleSelection(active: [task("a", .downloadingVideo)]))
        var opened = 0
        func display(_ target: ClipboardLinkTarget? = nil) {
            view.configure(target: target, selection: selection, surface: true, inline: false,
                           accessibilitySize: false, animated: false, accent: .blue,
                           openClipboard: { opened += 10 }, dismissClipboard: {}, openDownloads: {
                #expect(view.subviews.first is CollapsedDownloadRing)
                opened += 1
            })
            view.frame.size = CGSize(width: 320, height: view.intrinsicContentSize.height)
            view.layoutIfNeeded()
        }
        display()
        let first = try #require(view.subviews.first as? DownloadProgressCapsule)
        display()
        #expect(view.subviews.first === first)
        let open = try #require(descendants(RootBottomButton.self, in: first).first {
            $0.accessibilityLabel == selection.accessibilityLabel
        })
        open.sendActions(for: .touchUpInside)
        view.semanticContentAttribute = .forceRightToLeft
        display()
        let ring = try #require(view.subviews.first as? CollapsedDownloadRing)
        #expect(ring.frame.minX == 0 && view.intrinsicContentSize.height == 36)
        #expect(view.hitTest(CGPoint(x: 100, y: 18), with: nil) == nil)
        open.sendActions(for: .touchUpInside)
        try #require(descendants(RootBottomButton.self, in: ring).first).sendActions(for: .touchUpInside)
        #expect(view.subviews.first is DownloadProgressCapsule && opened == 1)
        display(.article)
        let banner = try #require(view.subviews.first as? ClipboardLinkBanner)
        display()
        for button in descendants(RootBottomButton.self, in: banner) { button.sendActions(for: .touchUpInside) }
        #expect(opened == 1 && view.subviews.first is DownloadProgressCapsule)
        view.reset()
        #expect(view.subviews.isEmpty && view.intrinsicContentSize == .zero)
    }

    @Test func floatingBarRoutesActionsAndSwitchesToSpinner() throws {
        let bar = DownloadProgressCapsule(showsSurface: true)
        let selection = try #require(DownloadCapsuleSelection(active: [task("a", .downloadingVideo)]))
        var actions: [String] = []
        bar.configure(selection, accent: .orange, inline: false, accessibilitySize: false, animated: false,
                      open: { actions.append("open") }, collapse: { actions.append("collapse") })
        layout(bar)
        let progress = try #require(descendants(UIProgressView.self, in: bar).first)
        #expect(!progress.isHidden && progress.progress == 0.25 && progress.bounds.width > 0)
        let buttons = descendants(RootBottomButton.self, in: bar)
        let open = try #require(buttons.first { $0.accessibilityLabel == selection.accessibilityLabel })
        let collapse = try #require(buttons.first { $0.accessibilityLabel == String(localized: "Collapse") })
        collapse.sendActions(for: .touchUpInside)
        open.sendActions(for: .touchUpInside)
        #expect(actions == ["collapse", "open"])
        let waiting = try #require(DownloadCapsuleSelection(active: [task("a", .retryingAudio, title: " ")]))
        bar.configure(waiting, accent: .orange, inline: false, accessibilitySize: false, animated: false,
                      open: {}, collapse: {})
        #expect(progress.isHidden)
        #expect(descendants(UIActivityIndicatorView.self, in: bar).contains { $0.isAnimating })
        #expect(open.accessibilityLabel == downloadPhaseWord(.retryingAudio))
    }

    @Test func accessoryAdaptsWithoutAddingSurfaceOrCollapse() throws {
        let bar = DownloadProgressCapsule(showsSurface: false)
        let selection = try #require(DownloadCapsuleSelection(active: [task("a", .downloadingAudio), task("b", .queued)]))
        let speed = try #require(selection.item.capsuleSpeedText)
        var actions: [String] = []
        func configure(inline: Bool, accessibility: Bool) -> [String] {
            bar.configure(selection, accent: .blue, inline: inline, accessibilitySize: accessibility, animated: false,
                          open: { actions.append("open") }, collapse: { actions.append("collapse") })
            layout(bar, width: inline ? 160 : 360)
            return descendants(UILabel.self, in: bar).filter { !$0.isHidden }.compactMap(\.text)
        }
        let regular = configure(inline: false, accessibility: false)
        #expect(regular.contains("Sample") && regular.contains(speed) && regular.contains("+1"))
        #expect(!configure(inline: false, accessibility: true).contains(speed))
        let inline = configure(inline: true, accessibility: false)
        #expect(!inline.contains("Sample") && !inline.contains(speed) && inline.contains("+1"))
        #expect(!bar.subviews.contains { $0 is UIVisualEffectView })
        #expect(bar.hitTest(.zero, with: nil) == nil)
        let button = try #require(bar.hitTest(CGPoint(x: 80, y: bar.bounds.midY), with: nil) as? RootBottomButton)
        #expect(button.accessibilityLabel == selection.accessibilityLabel)
        button.sendActions(for: .touchUpInside)
        #expect(actions == ["open"])
    }

    @Test func collapsedRingExpandsOnlyInsideCircleAndHandlesUnknownProgress() throws {
        let ring = CollapsedDownloadRing()
        var item = task("a", .downloadingVideo)
        item.fraction = .nan
        let selection = try #require(DownloadCapsuleSelection(active: [item]))
        var expanded = false
        ring.configure(selection, accent: .blue, animated: false) { expanded = true }
        layout(ring, width: 36)
        #expect(ring.bounds.height == 36 && ring.hitTest(.zero, with: nil) == nil)
        let button = try #require(ring.hitTest(CGPoint(x: 18, y: 18), with: nil) as? RootBottomButton)
        #expect(button.accessibilityLabel == "Sample, \(downloadPhaseWord(.downloadingVideo))")
        #expect(selection.item.capsuleBarFraction == nil)
        let spinner = try #require(descendants(UIActivityIndicatorView.self, in: ring).first)
        #expect(spinner.isAnimating)
        item.fraction = 1.5
        let complete = try #require(DownloadCapsuleSelection(active: [item]))
        ring.configure(complete, accent: .blue, animated: false) { expanded = true }
        #expect(!spinner.isAnimating && item.capsuleBarFraction == 1)
        button.sendActions(for: .touchUpInside)
        #expect(expanded)
    }
}
