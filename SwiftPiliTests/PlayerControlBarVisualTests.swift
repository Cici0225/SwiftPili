import SwiftUI
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Player control bar layout and visual parity")
struct PlayerControlBarVisualTests {
    @Test func playbackSubmenusKeepCurrentValueOnlyInMoreMenu() {
        typealias Builder = PlayerMoreUIMenuBuilder
        #expect(Builder.speedLabel(1.25) == "1.25×")
        #expect(Builder.speedLabel(-1) == "-1×")
        let actions = Builder.speedMenu(player: .shared) { false }.children.compactMap { $0 as? UIAction }
        let expected = PlayerMoreSheetPolicy.playbackRates(canReverse: PlayerViewModel.shared.canReversePlayback)
        #expect(actions.count == expected.count)
        for (rate, action) in zip(expected, actions) {
            #expect(action.title == Builder.speedLabel(Double(rate)))
            #expect(action.image == nil)
        }
        #expect(Builder.speedMenu(player: .shared) { false }.subtitle != nil)
        #expect(Builder.speedMenu(player: .shared, showsCurrent: false) { false }.subtitle == nil)
        #expect(Builder.resolutionMenu(player: .shared) { false }.subtitle != nil)
        #expect(Builder.resolutionMenu(player: .shared, showsCurrent: false) { false }.subtitle == nil)
    }

    @Test func portraitStandardViewPreservesLabelBeforeIconFallback() throws {
        let row = PlayerChromeButtonRow(frame: CGRect(x: 0, y: 0, width: 360, height: 44))
        let item = PlayerChromeItem(id: "collapse", label: "Standard View", symbol: "rectangle.topthird.inset.filled",
                                    title: "Standard View", style: .portraitMode, action: .tap {})
        row.configure(leading: [], trailing: [item])
        row.layoutIfNeeded()
        let button = try #require(row.subviews.first { $0.accessibilityIdentifier == item.id } as? UIButton)
        let full = button.bounds.width
        row.frame.size.width = full - 4
        row.layoutIfNeeded()
        #expect(button.bounds.width == full - 4)
        let minimumScale = try #require(button.titleLabel?.minimumScaleFactor)
        #expect(abs(minimumScale - 0.85) < 0.000001)
        #expect(button.titleLabel?.adjustsFontSizeToFitWidth == true)
        #expect(button.configuration?.attributedTitle != nil)
        row.frame.size.width = 44
        row.layoutIfNeeded()
        #expect(button.configuration?.attributedTitle == nil)
        #expect(button.configuration?.image != nil)
    }

    private func inlineContent() -> PlayerTopControlRow.Content {
        let actions = PlayerPageNavigationActions(onBack: {}, onHome: {}, onDownload: nil, onReport: nil)
        let quality = PlayerChromeItem(id: "quality", label: "Quality", symbol: "chevron.down",
                                       title: "1080P", style: .quality, action: .menu { [] })
        let toggle = PlayerChromeItem(id: "toggle", label: "Danmaku", symbol: DanmakuSymbolIcon.activeSymbolName,
                                      color: .biliAccent, style: .danmaku, action: .tap {})
        return .init(navigation: PlayerPageNavigationButtons.items(actions), playback: [quality, toggle])
    }

    private func buttons(_ row: PlayerTopControlRow) -> [UIButton] {
        // The hidden sizing row has real buttons, but none can be hit.
        row.subviews.filter { !$0.isHidden }.flatMap(\.subviews).compactMap { $0 as? UIButton }.filter { !$0.isHidden }
    }

    private func rect(_ button: UIButton, in row: UIView) -> CGRect {
        button.convert(button.bounds, to: row)
    }

    @Test func navigationMatchesPageSlotAndLeavesGapsForSurfaceGestures() throws {
        let row = PlayerTopControlRow(frame: CGRect(x: 0, y: 0, width: 366, height: 44))
        var content = inlineContent()
        for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
            row.semanticContentAttribute = direction
            row.configure(content)
            row.layoutIfNeeded()
            let back = try #require(buttons(row).first { $0.accessibilityIdentifier == "player.pageBack" })
            let home = try #require(buttons(row).first { $0.accessibilityIdentifier == "player.pageHome" })
            let quality = try #require(buttons(row).first { $0.accessibilityIdentifier == "quality" })
            let rtl = direction == .forceRightToLeft
            #expect(rect(back, in: row).minX == (rtl ? 322 : 0))
            #expect(rect(home, in: row).minX == (rtl ? 272 : 50))
            #expect(row.hitTest(CGPoint(x: rtl ? 319 : 47, y: 22), with: nil) == nil)
            #expect(row.hitTest(CGPoint(x: rtl ? 22 : 344, y: 22), with: nil) == nil)
            #expect(quality.configuration?.imagePlacement == .trailing)
            let insets = try #require(quality.configuration?.background.backgroundInsets)
            #expect(quality.bounds.height - insets.top - insets.bottom == 30)
            #expect(quality.configuration?.contentInsets.leading == 12)
        }
        content.navigation = []
        content.reservesNavigation = true
        row.configure(content)
        row.layoutIfNeeded()
        #expect(row.hitTest(CGPoint(x: 344, y: 22), with: nil) == nil)
        #expect(buttons(row).count == 2)
    }

    @Test func compactWidthsGroupToolsOnceAndRestoreQuality() throws {
        let row = PlayerTopControlRow()
        var content = inlineContent()
        content.playback[0].title = "1080P 60FPS"
        content.tools = [.init(id: "cast", label: "Cast", symbol: "airplayvideo", action: .tap {})]
        row.configure(content)
        for width: CGFloat in [366, 226, 182, 270, 640] {
            row.frame.size = CGSize(width: width, height: 44)
            row.layoutIfNeeded()
            let visible = buttons(row)
            let frames = visible.map { rect($0, in: row) }.sorted { $0.minX < $1.minX }
            #expect(frames.allSatisfy { $0.width >= 44 && $0.height == 44 && $0.maxX <= width - 44 })
            #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
            #expect(!visible.contains { $0.accessibilityIdentifier == "player.overflow" })
            let tools = visible.first { $0.accessibilityIdentifier == "player.tools" }
            #expect((tools?.menu != nil) == (width < 270))
            if width == 640 {
                let quality = try #require(visible.first { $0.accessibilityIdentifier == "quality" })
                #expect(quality.configuration?.attributedTitle != nil)
            }
        }
    }

    @Test func fullscreenSafeAreaAndReusedActions() throws {
        #expect(PlayerTopControlRow.isExpanded(width: 540 - 48, fullscreen: true))
        #expect(!PlayerTopControlRow.isExpanded(width: 560 - 120, fullscreen: true))
        #expect(PlayerTopControlRow.isExpanded(width: 540 - 24, fullscreen: false))
        let row = PlayerTopControlRow(frame: CGRect(x: 0, y: 0, width: 440, height: 44))
        var content = inlineContent()
        content.navigation = [.init(id: "exit", label: "Exit", symbol: "chevron.left", style: .navigation,
                                    canCollapse: false, action: .tap {})]
        content.fullscreen = true
        content.tools = [.init(id: "cast", label: "Cast", symbol: "airplayvideo", action: .tap {})]
        var actions: [Int] = []
        content.playback[1].action = .tap { actions.append(1) }
        row.configure(content)
        row.layoutIfNeeded()
        let toggle = try #require(buttons(row).first { $0.accessibilityIdentifier == "toggle" })
        let menu = try #require(buttons(row).first { $0.accessibilityIdentifier == "player.tools" })
        #expect(menu.showsMenuAsPrimaryAction)
        content.playback[1].action = .tap { actions.append(2) }
        row.configure(content)
        row.layoutIfNeeded()
        toggle.sendActions(for: .touchUpInside)
        row.reset()
        toggle.sendActions(for: .touchUpInside)
        #expect(actions == [2] && menu.menu == nil)
    }

    // Reconstruct the HEAD labels. Both sides need a live backdrop for material rendering.
    private func reference(width: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(["chevron.backward", "house"], id: \.self) { name in
                        Image(systemName: name).font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text("1080P").lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.biliAccent)
                    .frame(width: 24, height: 18)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                Color.clear.frame(width: 44, height: 44)
            }
            HStack(spacing: 4) {
                Image(systemName: "backward.end.fill").font(.body).frame(width: 44, height: 44)
                Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                Image(systemName: "gobackward.10").frame(width: 44, height: 44)
                Image(systemName: "goforward.10").opacity(0.35).frame(width: 44, height: 44)
                Spacer()
                Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44)
            }
            .font(.title3)
        }
        .frame(width: width)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .leftToRight)
    }

    @Test func compareHEADAndUIKitControls() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        defer { window.isHidden = true }
        for width: CGFloat in [296, 366] {
            let canvas = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 96))
            canvas.backgroundColor = UIColor(white: 0.26, alpha: 1)
            window.addSubview(canvas)
            defer { canvas.removeFromSuperview() }
            let baseline = UIHostingController(rootView: reference(width: width))
            baseline.safeAreaRegions = []
            baseline.view.frame = canvas.bounds.offsetBy(dx: 0, dy: 110)
            baseline.view.backgroundColor = canvas.backgroundColor
            window.addSubview(baseline.view)
            defer { baseline.view.removeFromSuperview() }
            baseline.view.layoutIfNeeded()
            let top = PlayerTopControlRow(frame: CGRect(x: 0, y: 0, width: width, height: 44))
            canvas.addSubview(top)
            top.semanticContentAttribute = .forceLeftToRight
            top.configure(inlineContent())
            top.layoutIfNeeded()

            let bottom = PlayerChromeButtonRow(frame: top.bounds)
            bottom.frame.origin.y = 52
            canvas.addSubview(bottom)
            bottom.semanticContentAttribute = .forceLeftToRight
            func item(_ name: String, style: PlayerChromeItem.Style = .transport, enabled: Bool = true) -> PlayerChromeItem {
                PlayerBottomChromeActions.button(name, name, name, enabled: enabled, style: style) {}
            }
            bottom.configure(leading: [item("backward.end.fill", style: .episode), item("arrow.counterclockwise"),
                                       item("gobackward.10"), item("goforward.10", enabled: false)],
                             trailing: [item("arrow.up.left.and.arrow.down.right")])
            canvas.layoutIfNeeded()
            let toggle = try #require(buttons(top).first { $0.accessibilityIdentifier == "toggle" })
            let bubble = try #require(toggle.imageView)
            let expected = try #require(UIImage(systemName: DanmakuSymbolIcon.activeSymbolName, withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold, scale: .medium)))
            #expect(abs(bubble.bounds.width - expected.size.width) <= 1)
            #expect(toggle.bounds.width >= 44 && toggle.bounds.height == 44)
            let forward = try #require(bottom.subviews.first { $0.accessibilityIdentifier == "player.goforward.10" } as? UIButton)
            #expect(!forward.isEnabled)
            #expect(forward.configuration?.baseForegroundColor == UIColor.white.withAlphaComponent(0.35))
            let rendered = try #require(forward.imageView)
            let symbol = try #require(UIImage(systemName: "goforward.10", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 20, weight: .regular, scale: .medium)))
            #expect(abs(rendered.bounds.width - symbol.size.width) <= 1)
            #expect(abs(rendered.tintColor.cgColor.alpha - 0.35) < 0.01)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let comparison = UIGraphicsImageRenderer(size: CGSize(width: width * 2 + 36, height: 120),
                                                      format: format).pngData { context in
                UIColor(white: 0.26, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: width * 2 + 36, height: 120))
                #expect(baseline.view.drawHierarchy(in: canvas.bounds.offsetBy(dx: 12, dy: 12), afterScreenUpdates: true))
                context.cgContext.translateBy(x: width + 24, y: 12)
                #expect(canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true))
            }
            Attachment.record(comparison, named: "controls-HEAD-left-UIKit-right-\(Int(width)).png")
        }
    }
}
