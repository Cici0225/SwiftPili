import Observation
import SwiftUI
import UIKit

// Stable across clock samples; only changes to the transport inputs rebuild the actions.
@MainActor
final class PlayerBottomChromeContent {
    let scope: PlayerBottomChromeOwner
    let showsTransport: Bool
    let showNetworkSpeed: Bool
    let leading: [PlayerChromeItem]
    let trailing: [PlayerChromeItem]

    init(actions: PlayerBottomChromeActions, showsTransport: Bool, showNetworkSpeed: Bool) {
        scope = actions.scope
        self.showsTransport = showsTransport
        self.showNetworkSpeed = showNetworkSpeed
        leading = showsTransport ? actions.transportItems : []
        trailing = showsTransport ? [actions.fullscreenItem] : []
    }
}

final class PlayerControlsContainer: UIView {
    let bottom = PlayerBottomChromeView()
    private(set) var top: PlayerTopControlContainer?
    private var topHeight: CGFloat = 0
    private var inlineControls = false
    private weak var lastContent: PlayerBottomChromeContent?
    private var lastLayout: PlayerBottomChromeLayout?
    let seekRuntime = SeekStripRuntime()
    private var controlsRevision: UInt64 = 0
    private var stripRevision: UInt64 = 0
    private var refreshControls: (() -> Void)?
    private var refreshStrip: (() -> Void)?

    struct Preferences {
        let danmaku: Binding<Bool>
        let highEnergy: Bool
        let loading: String
        let persistence: String
        let legacySpeed: Bool
        var resolvedShowNetworkSpeed: Bool {
            guard let mode = PlayerLoadingDisplayMode(rawValue: loading) else { return legacySpeed }
            return mode == .seekBarCapsule
        }

        @MainActor static func current() -> Self { PlayerStagePreferences.shared.currentControls() }
    }

    func bind(_ input: PlayerControlsInput, display: PlayerControlsDisplay, panels: PlayerMorePanelController,
              preferences: Preferences = .current()) {
        isUserInteractionEnabled = display.enabled
        let player = input.player
        let toggle = Binding<Bool>(get: { preferences.danmaku.wrappedValue }, set: { [weak self] value in
            preferences.danmaku.wrappedValue = value
            self?.refreshControls?()
        })
        refreshControls = { [weak self] in
            guard let self else { return }
            self.controlsRevision &+= 1
            let token = self.controlsRevision
            let (layout, content) = withObservationTracking {
                let fullscreen = player.isFullscreen
                let layout = PlayerTopControlContainer.Layout(
                    fullscreen: fullscreen, top: PlayerPageNavigationButtons.topPadding + input.chromeInsets.top,
                    horizontal: input.chromeInsets.horizontal + (fullscreen ? 0 : PlayerPageNavigationButtons.inlineHorizontalPadding))
                let scope = PlayerBottomChromeOwner(owner: input.owner,
                    lease: input.isCurrentOwner ? (input.screenLease ?? player.currentOwnerLease) : nil,
                    sceneID: display.sceneID, receipt: input.presentationReceipt, hostIdentity: input.fullscreenHostIdentity)
                let actions = PlayerBottomChromeActions(player: player, scope: scope, danmakuEnabled: toggle.wrappedValue)
                return (layout, PlayerBottomChromeContent(actions: actions,
                    showsTransport: input.transportPlacement == .playerBottomEdge && !input.suppressTransportRow,
                    showNetworkSpeed: preferences.resolvedShowNetworkSpeed))
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self, self.controlsRevision == token else { return }
                    self.refreshControls?()
                }
            }
            let bar = input.topInput(sceneID: display.sceneID, enabled: toggle, panels: panels)
            self.inlineControls = !layout.fullscreen
            self.installTop(height: layout.height).bind(bar, layout: layout)
            let session = SeekStripRuntime.Session(runtime: self.seekRuntime, player: player, owner: input.owner,
                isCurrentOwner: input.isCurrentOwner, gestureDisplay: input.gestureDisplay, chromeInsets: input.chromeInsets,
                containerHeight: input.containerHeight, suppressScrubPreview: input.suppressScrubPreview,
                embeddedInBottomBar: true, controlAnimation: input.controlAnimation, bottomChrome: content,
                highEnergyBarEnabled: preferences.highEnergy, loadingDisplayModeRaw: preferences.loading,
                speedCapsulePersistenceRaw: preferences.persistence, legacyShowNetworkSpeed: preferences.legacySpeed)
            self.refreshStrip = { [weak self] in
                guard let self else { return }
                self.stripRevision &+= 1
                let stamp = self.stripRevision
                let (plan, strip) = withObservationTracking {
                    let plan = session.plan(active: display.active, scale: display.scale)
                    return (plan, plan.bottomStrip())
                } onChange: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.stripRevision == stamp else { return }
                        self.refreshStrip?()
                    }
                }
                self.bindBottom(player: player, gestureDisplay: input.gestureDisplay, content: content,
                                layout: plan.layout, strip: strip, lifecycle: plan.lifecycle, display: display)
            }
            // Subscribe the mounted strip to playback time outside the parent
            // page's observation scope. A newer bind or reset supersedes this one.
            guard display.active, input.isCurrentOwner, self.window != nil else {
                self.refreshStrip?()
                return
            }
            self.stripRevision &+= 1
            Task { @MainActor [weak self, stamp = self.stripRevision] in
                guard let self, self.stripRevision == stamp else { return }
                self.refreshStrip?()
            }
        }
        refreshControls?()
    }

    func bindBottom(player: PlayerViewModel, gestureDisplay: PlayerGestureDisplay,
                    content: PlayerBottomChromeContent, layout: PlayerBottomChromeLayout?,
                    strip: PlayerBottomChromeView.Strip?, lifecycle: SeekStripRuntime.Lifecycle,
                    display: PlayerControlsDisplay) {
        let view = bottom
        guard let layout else {
            lastLayout = nil
            view.reset()
            return
        }
        if lastContent !== content || lastLayout != layout {
            lastContent = content
            lastLayout = layout
            view.configure(layout: layout, leading: content.leading, trailing: content.trailing)
        }
        view.mount.bind(lifecycle, to: view)
        view.readout.bind(PlayerTransportTimeRow(
            player: player, owner: content.scope, gestureDisplay: gestureDisplay, showNetworkSpeed: content.showNetworkSpeed,
            accessibilityEnabled: display.accessibilityEnabled, localeIdentifier: display.localeIdentifier,
            accent: display.accent, reduceMotion: display.motion.reduceMotion
        ))
        var next = strip
        next?.bar.accent = display.accent
        next?.bar.reduceMotion = display.motion.reducesGeometry
        if !display.enabled { next?.bar.enabled = false }
        view.updateStrip(next)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(bottom)
    }

    required init?(coder: NSCoder) { nil }

    func installTop(height: CGFloat) -> PlayerTopControlContainer {
        let host = top ?? PlayerTopControlContainer(frame: .zero)
        if top == nil {
            top = host
            addSubview(host)
        }
        topHeight = height
        setNeedsLayout()
        return host
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The video remains edge-to-edge. Only the buttons need to clear
        // the cover display’s vertical system controls.
        var area = bounds
        if inlineControls, usesFoldingDetailLayout, safeAreaLayoutGuide.layoutFrame.width > 0 {
            area.origin.x = safeAreaLayoutGuide.layoutFrame.minX
            area.size.width = safeAreaLayoutGuide.layoutFrame.width
        }
        bottom.frame = area
        top?.frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: topHeight)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    func reset() {
        controlsRevision &+= 1
        stripRevision &+= 1
        refreshControls = nil
        refreshStrip = nil
        lastContent = nil
        lastLayout = nil
        top?.reset()
        top?.removeFromSuperview()
        top = nil
        bottom.reset()
    }
}

@MainActor
struct PlayerBottomChromeActions {
    let player: PlayerViewModel
    let scope: PlayerBottomChromeOwner
    let danmakuEnabled: Bool

    static func button(_ id: String, _ label: String, _ symbol: String, enabled: Bool = true,
                       required: Bool = false, title: String? = nil, style: PlayerChromeItem.Style = .transport,
                       perform: @escaping () -> Void) -> PlayerChromeItem {
        PlayerChromeItem(id: "player.\(id)", label: label, symbol: symbol, title: title,
                         color: enabled ? .white : .white.withAlphaComponent(0.35),
                         style: style, enabled: enabled, canCollapse: !required,
                         action: .tap { if enabled { perform() } })
    }

    private func transportItem(_ id: String, _ label: String, _ symbol: String, enabled: Bool = true,
                               required: Bool = false, title: String? = nil, style: PlayerChromeItem.Style = .transport,
                               perform: @escaping () -> Void) -> PlayerChromeItem {
        let generation = player.loadGeneration
        let fullscreen = player.isFullscreen
        let account = AccountManager.shared.identityRevision
        return Self.button(id, label, symbol, enabled: enabled, required: required, title: title, style: style) {
            guard scope.isCurrent(for: player), player.loadGeneration == generation,
                  account == AccountManager.shared.identityRevision,
                  player.isFullscreen == fullscreen else { return }
            perform()
        }
    }

    var fullscreenItem: PlayerChromeItem {
        let fullscreen = player.isFullscreen
        return transportItem("fullscreen", fullscreen ? String(localized: "Exit fullscreen") : String(localized: "Enter fullscreen"),
                             fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                             required: true) {
            player.requestFullscreenTransition(target: !fullscreen, source: .button)
        }
    }

    var transportItems: [PlayerChromeItem] {
        var items: [PlayerChromeItem] = []
        if player.onPreviousEpisode != nil {
            items.append(transportItem("previous", String(localized: "Previous Episode"), "backward.end.fill", style: .episode) {
                guard let previous = player.onPreviousEpisode else { return }
                player.cancelEndedAutoAdvance()
                previous()
            })
        }
        let label = player.playbackEnded ? String(localized: "Replay")
            : (player.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
        let symbol = player.playbackEnded ? "arrow.counterclockwise" : (player.isPlaying ? "pause.fill" : "play.fill")
        items.append(transportItem("playPause", label, symbol, required: true) { player.togglePlayPause() })
        if player.onNextEpisode != nil {
            items.append(transportItem("next", String(localized: "Next Episode"), "forward.end.fill", style: .episode) {
                guard let next = player.onNextEpisode else { return }
                player.cancelEndedAutoAdvance()
                next()
            })
        }
        if player.mode.isSeekable {
            items.append(transportItem("rewind", String(localized: "Rewind 10 seconds"), "gobackward.10") {
                guard player.mode.isSeekable else { return }
                player.seek(to: max(0, player.displayTime - 10))
            })
            items.append(transportItem("forward", String(localized: "Forward 10 seconds"), "goforward.10",
                                       enabled: !player.playbackEnded) {
                guard player.mode.isSeekable, !player.playbackEnded else { return }
                player.seek(to: min(player.duration, player.displayTime + 10))
            })
        }
        let online = player.mode.usesOnlineVODServices
        let loggedIn = AuthManager.shared.isLoggedIn
        let send = DetailDanmakuEntryPolicy.chromeShowsSendEntry(usesOnlineVODServices: online,
            danmakuEnabled: danmakuEnabled, isLoggedIn: loggedIn, isFullscreen: player.isFullscreen)
        if send || DetailDanmakuEntryPolicy.chromeShowsLoginToSend(usesOnlineVODServices: online,
            danmakuEnabled: danmakuEnabled, isLoggedIn: loggedIn, isFullscreen: player.isFullscreen) {
            let title = send ? String(localized: "Send danmaku") : String(localized: "Log in to send danmaku")
            items.append(transportItem(send ? "danmakuComposer" : "danmakuLoginToSend", title,
                                       send ? "paperplane" : "person.crop.circle", title: title, style: .compose) {
                guard danmakuEnabled, DanmakuFeatureGate.isEnabled(), player.mode.usesOnlineVODServices,
                      AuthManager.shared.isLoggedIn == send else { return }
                if send { player.fullscreenDanmakuComposerPresented = true }
                else { player.requestLoginFromFullscreen(sceneID: scope.sceneID) }
            })
        }
        return items
    }
}
