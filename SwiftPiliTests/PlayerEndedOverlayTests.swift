import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PlayerEndedOverlayTests {
    private func layout(_ width: CGFloat, _ height: CGFloat, countdown: Bool = false,
                        count: Int = 4) -> PlayerEndedOverlayLayout? {
        PlayerEndedOverlayLayout(size: CGSize(width: width + 28, height: height + 138),
            fullscreen: false, portrait: false, insets: .zero, transport: .playerBottomEdge,
            countdown: countdown, selectableCount: count)
    }

    @Test func compactRequiresBothHeightThresholdsAndYieldsToCountdown() {
        #expect(layout(1, 200) == nil)
        #expect(layout(300, 1) == nil)
        #expect(layout(320, 55)?.showsTitle == false)
        #expect(layout(320, 56)?.showsTitle == true)
        #expect(layout(320, 73)?.count == 0)
        #expect(layout(320, 74)?.count == 1)
        #expect(layout(320, 74)?.showsTitle == false)
        #expect(layout(320, 74)?.thumbnail == CGSize(width: 64, height: 36))
        #expect(layout(320, 135, countdown: true)?.count == 0)
        #expect(layout(320, 135, countdown: true)?.showsInlineReplay == false)
        func host(_ height: CGFloat) -> Int? {
            PlayerEndedOverlayLayout(size: CGSize(width: 380, height: height), fullscreen: false,
                portrait: false, insets: .init(top: 0, bottom: 10, horizontal: 0), transport: .hostOwned,
                countdown: false, selectableCount: 1)?.count
        }
        #expect(host(204) == 0)
        #expect(host(205) == 1)
    }

    @Test func fullscreenClearancesAndCardLimits() throws {
        let insets = PlayerChromeInsets(top: 47, bottom: 34, horizontal: 10)
        let portrait = try #require(PlayerEndedOverlayLayout(size: CGSize(width: 390, height: 844),
            fullscreen: true, portrait: true, insets: insets, transport: .playerBottomEdge,
            countdown: false, selectableCount: 4))
        #expect(portrait.area == CGRect(x: 16, y: 107, width: 358, height: 599))
        #expect(portrait.count == 2 && portrait.cardWidth == 173)
        #expect(portrait.thumbnail == CGSize(width: 173, height: 97))
        let landscape = try #require(PlayerEndedOverlayLayout(size: CGSize(width: 1024, height: 700),
            fullscreen: true, portrait: false, insets: insets, transport: .hostOwned,
            countdown: true, selectableCount: 4))
        #expect(landscape.area == CGRect(x: 34, y: 107, width: 956, height: 543))
        #expect(landscape.cardWidth == 216 && landscape.titleLines == 2)
        #expect(landscape.bannerWidth == 540 && landscape.showsSeparateReplay)
    }

    @Test func countdownReplayAndRecommendationsFollowAvailableArea() {
        #expect(layout(560, 136, countdown: true)?.showsInlineReplay == true)
        #expect(layout(560, 155, countdown: true)?.count == 0)
        #expect(layout(560, 156, countdown: true)?.showsInlineReplay == false)
        #expect(layout(560, 156, countdown: true, count: 0)?.showsInlineReplay == true)
        #expect(layout(299, 156)?.count == 1)
        #expect(layout(300, 156)?.count == 2)
        #expect(layout(459, 156)?.count == 2)
        #expect(layout(460, 156)?.count == 3)
        #expect(layout(460, 198)?.titleLines == 1)
        #expect(layout(460, 199)?.titleLines == 2)
        #expect(layout(600, 251, countdown: true)?.showsSeparateReplay == false)
        #expect(layout(600, 252, countdown: true)?.showsSeparateReplay == true)
    }

    private func visible(_ view: UIView) -> [UIView] {
        guard !view.isHidden else { return [] }
        return [view] + view.subviews.flatMap { visible($0) }
    }

    private func countdown(_ remaining: Int) -> PlayerEndedAutoAdvanceState {
        .init(totalSeconds: 4, remainingSeconds: remaining, title: "", coverURL: nil,
              authorName: "Author", durationSeconds: nil)
    }

    @Test func countdownKeepsRingAndBarInSyncWithoutDuplicateSpokenSeconds() throws {
        let banner = PlayerEndedCountdownView()
        banner.configure(countdown(4), compact: true, showsReplay: false, accent: .orange, reduceMotion: true)
        let layers = banner.subviews.flatMap { $0.layer.sublayers ?? [] }.compactMap { $0 as? CAShapeLayer }
            .filter { $0.strokeColor == UIColor.orange.cgColor }
        #expect(layers.count == 2)
        #expect(layers.allSatisfy { $0.strokeEnd == 0.08 })
        let labels = banner.subviews.compactMap { $0 as? UILabel }
        let seconds = try #require(labels.first { $0.text == "4" })
        #expect(!seconds.isAccessibilityElement && seconds.bounds.width == 30)
        #expect(labels.contains { $0.text == String(localized: "Next Episode") })
        #expect(labels.contains { $0.text == "Author" && $0.isHidden })
        banner.configure(countdown(1), compact: false, showsReplay: true, accent: .orange, reduceMotion: true)
        #expect(seconds.text == "1" && seconds.bounds.width == 38)
        #expect(labels.contains { $0.text == "Author" && !$0.isHidden })
        #expect(layers.allSatisfy { $0.strokeEnd == 0.75 && $0.animation(forKey: "strokeEnd") == nil })
        #expect(banner.replay.accessibilityLabel == String(localized: "Replay"))
    }

    @Test func reuseRoutesOnlyCurrentActionsAndRetiresHiddenCards() throws {
        let view = PlayerEndedOverlayView(frame: CGRect(x: 0, y: 0, width: 540, height: 330))
        var calls: [String] = []
        func render(_ id: String, advance: Bool = false, selectable: Bool = true) {
            let item = PlayerEndedRecommendation(id: id, bvid: id, title: "Title", authorName: "Author",
                                                durationSeconds: id == "A" ? 5 : 3661)
            let select: (PlayerEndedRecommendation) -> Void = { calls.append($0.id) }
            view.configure(.init(isFullscreen: false, isPortraitFullscreen: false, chromeInsets: .zero,
                transportPlacement: .playerBottomEdge, autoAdvance: advance ? countdown(2) : nil,
                recommendations: [item], onReplay: { calls.append("replay" + id) },
                onNextEpisode: { calls.append("next" + id) }, onPlayAutoAdvanceNow: { calls.append("play" + id) },
                onCancelAutoAdvance: { calls.append("cancel" + id) }, onSelectRecommendation: selectable ? select : nil,
                reduceMotion: true, reduceTransparency: advance, accent: .orange))
            view.layoutIfNeeded()
        }
        func control(_ id: String) -> UIControl? {
            visible(view).first { $0.accessibilityIdentifier == "player." + id } as? UIControl
        }
        render("A", advance: true)
        #expect(control("replayButton") == nil && control("endedNextEpisodeButton") == nil)
        #expect(view.subviews.compactMap { $0 as? UIVisualEffectView }.first?.isHidden == true)
        control("endedAutoAdvancePlayNow")?.sendActions(for: .touchUpInside)
        control("endedAutoAdvanceCancel")?.sendActions(for: .touchUpInside)
        let card = try #require(control("endedRecommendation.A"))
        #expect(card.accessibilityLabel?.contains("00:05") == true)
        #expect(card.accessibilityActivate())
        render("B")
        #expect(control("endedAutoAdvancePlayNow") == nil)
        #expect(control("endedRecommendation.A") == nil)
        #expect(control("endedRecommendation.B") === card)
        #expect(card.accessibilityLabel?.contains("1:01:01") == true)
        card.sendActions(for: .touchUpInside)
        control("replayButton")?.sendActions(for: .touchUpInside)
        control("endedNextEpisodeButton")?.sendActions(for: .touchUpInside)
        render("C", advance: true, selectable: false)
        #expect(control("endedRecommendation.C") == nil)
        #expect(!card.accessibilityActivate())
        card.sendActions(for: .touchUpInside)
        control("replayButton")?.sendActions(for: .touchUpInside)
        view.reset()
        #expect(control("replayButton") == nil)
        #expect(calls == ["playA", "cancelA", "A", "B", "replayB", "nextB", "replayC"])
    }
}
