import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct VideoDetailFloatingPlaylistCapsuleTests {
    private func queue(_ name: String = "Favorites", index: Int = 0,
                       order: PlaylistOrderMode = .sequential) -> PlaybackQueueContext {
        let items = (1...3).map { id in
            PlaybackQueueItem(id: "item-\(id)", aid: id, cid: id, title: "Item \(id)", artist: "Artist",
                              originRoute: .videoDetail(.aid(id)), originScreenRoute: .video(.aid(id)))
        }
        return .init(kind: .playlist(name: name), items: items, currentIndex: index, playlistOrderMode: order)
    }

    @Test func playlistDrawerRejectsStaleActionsAfterSameNameQueueReplacement() {
        let identity = PlaylistDrawerController.MenuIdentity(queue())
        #expect(identity.matches(queue(index: 1)))
        var replacement = queue()
        replacement.items[2] = PlaybackQueueItem(
            id: "item-4", aid: 4, cid: 4, title: "Item 4", artist: "Artist",
            originRoute: .videoDetail(.aid(4)), originScreenRoute: .video(.aid(4)))
        #expect(!identity.matches(replacement))
    }

    private func surface(_ button: FloatingPlaylistButton) throws -> UIVisualEffectView {
        try #require(button.subviews.compactMap { $0 as? UIVisualEffectView }.first)
    }

    @Test func rapidReversalKeepsOnlyLatestPlaylistAction() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let view = VideoDetailPlaylistView(frame: CGRect(x: 0, y: 0, width: 350, height: 48))
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        var taps: [Int] = []
        func show(_ index: Int?) {
            view.update(index.map { queue(index: $0) }, playing: true,
                        motion: .init(reduceMotion: false, prefersCrossFade: false),
                        accent: .systemPink, opaque: false, animated: true) {
                taps.append(index ?? -1)
            }
        }
        show(0)
        show(nil)
        #expect(!view.button.accessibilityActivate())
        show(1)
        show(2)
        view.button.sendActions(for: .touchUpInside)
        #expect(taps == [2])
        #expect(view.button.alpha == 1 && view.button.transform == .identity)
        view.reset()
        #expect(!view.button.animatingWaveform && !view.button.accessibilityActivate())
    }

    @Test func reducedPlaylistTransitionDoesNotMoveOrInterceptHiddenTaps() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let view = VideoDetailPlaylistView(frame: CGRect(x: 0, y: 0, width: 350, height: 48))
        window.addSubview(view)
        defer { view.removeFromSuperview() }
        let motion = AppMotionPreferences(reduceMotion: true, prefersCrossFade: false)
        for item in [queue(), nil] {
            view.update(item, playing: true, motion: motion, accent: .systemPink,
                        opaque: true, animated: true) { Issue.record("Unexpected tap") }
            #expect(view.button.transform == .identity)
            #expect(!view.button.animatingWaveform)
        }
        #expect(view.hitTest(CGPoint(x: 175, y: 24), with: nil) == nil)
        #expect(!view.button.accessibilityActivate())
    }

    @Test func switchesPlaybackAndOrderWithoutRetainingOldAction() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let button = FloatingPlaylistButton(frame: .zero)
        var taps: [String] = []
        func update(_ data: PlaybackQueueContext, playing: Bool, reduced: Bool = false) {
            button.configure(queue: data, isPlaying: playing, accent: .systemPink,
                             reduceMotion: reduced, reduceTransparency: false) {
                taps.append(data.playlistName ?? "")
            }
            button.frame.size = button.sizeThatFits(CGSize(width: 350, height: 100))
            button.layoutIfNeeded()
        }
        update(queue(), playing: true)
        #expect(!button.animatingWaveform)
        window.addSubview(button)
        defer { button.removeFromSuperview() }
        let content = try surface(button).contentView
        let icons = content.subviews.compactMap { $0 as? UIImageView }
        let playback = try #require(icons.first { $0.tintColor == UIColor.systemPink })
        let order = try #require(icons.first { $0.isHidden })
        let waveform = try #require(playback.image)
        #expect(button.animatingWaveform)
        #expect(button.accessibilityValue == "1/3")
        #expect(button.accessibilityIdentifier == "videoDetail.playlistCapsule")
        #expect(button.isAccessibilityElement && button.accessibilityTraits.contains(.button))
        #expect(button.accessibilityHint == String(localized: "Open playlist"))
        #expect(content.subviews.allSatisfy { !$0.isAccessibilityElement })
        update(queue("Next", index: 1, order: .loopList), playing: false)
        #expect(!button.animatingWaveform && playback.image != waveform)
        #expect(!order.isHidden)
        let loop = try #require(order.image)
        #expect(button.accessibilityLabel == String(format: String(localized: "Playing: %@"), "Next"))
        #expect(button.accessibilityValue == "2/3")
        button.sendActions(for: .touchUpInside)
        let shuffled = queue("Mix", index: 2, order: .shuffle)
        update(shuffled, playing: true, reduced: true)
        #expect(!button.animatingWaveform && playback.image == waveform)
        #expect(order.image != nil && order.image != loop)
        update(shuffled, playing: true)
        #expect(button.animatingWaveform && button.accessibilityValue == "3/3")
        button.removeFromSuperview()
        #expect(!button.animatingWaveform)
        window.addSubview(button)
        #expect(button.animatingWaveform)
        #expect(button.accessibilityActivate())
        button.reset()
        button.sendActions(for: .touchUpInside)
        #expect(!button.accessibilityActivate())
        #expect(!button.animatingWaveform && !button.isEnabled)
        #expect(taps == ["Next", "Mix"])
    }

    @Test func dynamicTypeAndNarrowWidthsPreserveTheTrailingControls() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 800))
        let button = FloatingPlaylistButton(frame: .zero)
        window.addSubview(button)
        defer { button.removeFromSuperview() }
        button.semanticContentAttribute = .forceLeftToRight
        button.traitOverrides.horizontalSizeClass = .compact
        button.traitOverrides.preferredContentSizeCategory = .large
        let title = String(repeating: "Playlist ", count: 40)
        button.configure(queue: queue(title, order: .shuffle), isPlaying: false, accent: .systemRed,
                         reduceMotion: true, reduceTransparency: true, onTap: {})
        func layout(width: CGFloat) {
            button.updateTraitsIfNeeded()
            button.frame.size = button.sizeThatFits(CGSize(width: width, height: 0))
            button.setNeedsLayout()
            button.layoutIfNeeded()
        }
        layout(width: 260)
        let content = try surface(button).contentView
        let labels = content.subviews.compactMap { $0 as? UILabel }
        let name = try #require(labels.first { $0.text == title })
        let count = try #require(labels.first { $0.text == "1/3" })
        let compactHeight = button.bounds.height
        let compactFont = name.font.pointSize
        #expect(name.numberOfLines == 1 && name.lineBreakMode == .byTruncatingTail)
        #expect(name.bounds.width < name.intrinsicContentSize.width)
        #expect(count.bounds.width >= count.intrinsicContentSize.width)
        #expect(button.accessibilityLabel?.contains(title) == true)
        button.traitOverrides.horizontalSizeClass = .regular
        layout(width: 440)
        #expect(name.font.pointSize > compactFont)
        button.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        layout(width: 180)
        #expect(button.bounds.height > compactHeight)
        for direction: UISemanticContentAttribute in [.forceLeftToRight, .forceRightToLeft] {
            button.semanticContentAttribute = direction
            layout(width: 180)
            let frames = content.subviews.map(\.frame).sorted { $0.minX < $1.minX }
            #expect(abs((frames.first?.minX ?? 0) - 14) < 0.01)
            #expect(abs((frames.last?.maxX ?? 0) - 166) < 0.01)
            for (left, right) in zip(frames, frames.dropFirst()) {
                #expect(left.maxX <= right.minX + 0.01)
            }
            #expect(count.bounds.width > 0)
            #expect((name.frame.minX < count.frame.minX) == (direction == .forceLeftToRight))
        }
    }

    @Test func materialFallbackAndCapsuleHitShapeSurviveReconfiguration() throws {
        let button = FloatingPlaylistButton(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        func configure(opaque: Bool) {
            button.configure(queue: .init(kind: .videoParts(aid: 1), items: []), isPlaying: false,
                             accent: .systemBlue, reduceMotion: true, reduceTransparency: opaque, onTap: {})
            button.layoutIfNeeded()
        }
        configure(opaque: true)
        let glass = try surface(button)
        #expect(glass.effect == nil && glass.layer.borderWidth == AppStroke.hairlineWidth)
        #expect(glass.layer.cornerRadius == 21)
        #expect(button.accessibilityValue == "0/0")
        #expect(button.accessibilityLabel == String(format: String(localized: "Playing: %@"), String(localized: "Playlist")))
        #expect(button.hitTest(CGPoint(x: 1, y: 1), with: nil) == nil)
        #expect(button.hitTest(CGPoint(x: 160, y: 21), with: nil) === button)
        configure(opaque: false)
        if #available(iOS 26.0, *) {
            let effect = try #require(glass.effect as? UIGlassEffect)
            #expect(effect.isInteractive && glass.layer.borderWidth == 0)
        } else {
            #expect(glass.effect is UIBlurEffect && glass.layer.borderWidth == AppStroke.hairlineWidth)
        }
        configure(opaque: true)
        #expect(glass.effect == nil && glass.layer.borderWidth == AppStroke.hairlineWidth)
    }
}
