import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct PlayerPlaybackErrorTests {
    @Test func retryOnlyForTransientErrors() {
        let view = PlayerPlaybackErrorView()
        var retries: [PlaybackUnavailability] = []
        for reason in PlaybackUnavailability.allCases.reversed() {
            view.configure(message: reason.message, unavailability: reason, fullscreen: true,
                           chrome: .zero, accent: .systemOrange) { retries.append(reason) }
            #expect(view.detail.text == reason.message)
            #expect(view.retry.isHidden == !reason.isRetryable)
            #expect(view.retry.isEnabled == reason.isRetryable)
            view.retry.sendActions(for: .touchUpInside)
        }
        #expect(retries == [.streamUnreachable])
    }

    @Test func refreshReplacesActionAndDetachRetiresIt() {
        let view = PlayerPlaybackErrorView()
        var calls: [Int] = []
        for index in 1...2 {
            view.configure(message: "Error", unavailability: nil, fullscreen: false,
                           chrome: .zero, accent: .systemBlue) { calls.append(index) }
        }
        #expect(view.heading.text == String(localized: "Playback Failed"))
        #expect(view.retry.accessibilityIdentifier == "player.retryButton")
        view.retry.sendActions(for: .touchUpInside)
        view.detach()
        view.retry.isEnabled = true
        view.retry.sendActions(for: .touchUpInside)
        #expect(calls == [2])
    }

    @Test func retryFitsInlineAndFullscreenStages() throws {
        let view = PlayerPlaybackErrorView()
        for size in [CGSize(width: 320, height: 180), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844)] {
            let full = size.height > 180
            view.frame.size = size
            view.traitOverrides.preferredContentSizeCategory = full ? .large : .accessibilityExtraExtraExtraLarge
            view.semanticContentAttribute = full ? .forceLeftToRight : .forceRightToLeft
            let chrome = PlayerChromeInsets(top: full ? 40 : 0, bottom: full ? 20 : 0, horizontal: full ? 24 : 0)
            view.configure(message: String(repeating: "Network unavailable. ", count: 12), unavailability: .streamUnreachable,
                           fullscreen: full, chrome: chrome, accent: .systemPink) {}
            view.layoutIfNeeded()
            let icon = try #require(view.subviews.compactMap { $0 as? UIImageView }.first)
            #expect(!icon.frame.intersects(view.heading.frame))
            #expect(view.heading.frame.maxY <= view.detail.frame.minY)
            #expect(view.detail.frame.maxY <= view.retry.frame.minY)
            #expect(view.bounds.contains(view.retry.frame))
            #expect(view.retry.frame.height >= 44 && view.retry.frame.width >= 44)
            #expect(view.detail.frame.width <= (full ? 380 : 300))
            #expect(view.hitTest(view.retry.center, with: nil) === view.retry)
        }
    }
}
