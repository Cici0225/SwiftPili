import UIKit

@MainActor
struct LiveRoomStageBinding {
    let roomID: Int
    let routePosition: PlayerRoutePosition?
    let viewModel: LiveRoomViewModel
    let player: PlayerViewModel
    let state: LiveRoomStageState
    let active: Bool
    let roomAvailability: LiveRoomAvailability
    let outer: LiveRoomStageState.OuterLayout
    let navigation: PlayerPageNavigationActions
    let hasInput: Bool
    let hasTransport: Bool
    let target: PlayerViewportTarget
    let playback: PlayerViewportController.Configuration?
}

extension LiveRoomStageController {
    func updateRoom(_ content: LiveRoomStageBinding, controls: LiveRoomPortraitController.Playback,
                    environment env: AppServiceEnvironment,
                    coordinator: AppCoordinator, dismiss: @escaping @MainActor () -> Void) {
        let roomID = content.roomID
        let routePosition = content.routePosition
        let viewModel = content.viewModel
        let player = content.player
        let state = content.state
        let active = content.active
        let roomAvailability = content.roomAvailability
        let outer = content.outer
        let standardLayout = outer.standard
        let immersive = standardLayout == nil
        let auth = env.authManager
        let surface = env.appSurface
        bindRoom(state: state, model: viewModel, player: player, accounts: env.accountManager,
                 auth: auth, coordinator: coordinator, roomID: roomID, position: routePosition)
        let routeActive = coordinator.isActivePlayerRoute(.live(roomID), position: routePosition)
        guard updateViewport(active: routeActive, fullscreen: player.isFullscreenPresentationActive) else { return }
        mountPlayer(target: content.target, outer: outer, player: player, room: viewModel,
                    roomID: roomID, routeActive: routeActive,
                    active: active, scale: env.displayScale)
        let session = auth.sessionGeneration
        let draft = state.draft
        let lease = viewModel.playerOwnerLease
        updateScale(state: state, immersive: immersive, lease: lease, player: player)
        let current: @MainActor () -> Bool = { [active, coordinator, roomID, routePosition, auth, player, state] in
            active && auth.sessionGeneration == session && state.draft === draft
                && !player.isFullscreenPresentationActive
                && coordinator.isActivePlayerRoute(.live(roomID), position: routePosition)
        }
        let ownsPlayback = { [player, viewModel, roomID] in
            guard current(), let lease, viewModel.playerOwnerLease == lease else { return false }
            return player.isCurrentPresentationSource(lease: lease, source: .live(roomID: roomID))
        }
        let profile: (Int) -> Void = { [coordinator] uid in
            if uid > 0, current() { coordinator.navigate(to: .userSpace(uid)) }
        }
        let canEdit = { [auth, viewModel] in
            LiveRoomStageState.canEdit(
                active: current(), loggedIn: auth.isLoggedIn,
                offline: viewModel.roomAvailability.isOffline,
                immersive: immersive, hasInfo: viewModel.roomInfo != nil)
        }
        let allowed = canEdit()
        configureInput(state: state, allowed: allowed, immersive: immersive,
                       model: viewModel, player: player)
        let focus: (Bool) -> Void = { [state] value in
            guard current() else { return }
            state.setInputFocus(value, allowed: canEdit())
        }
        let submit = { [roomID, viewModel] in
            guard canEdit() else { return }
            draft.send(roomID: roomID, viewModel: viewModel, keepFocus: true)
        }
        let accent = UIColor(env.accentStore.semanticAccent)
        let reduced = env.effectiveReduceTransparency
        let focused = allowed && state.focused
        if let standardLayout {
            let cinematic = surface == .cinematic
            let config = LiveRoomStandardController.Configuration(
                roomID: roomID, session: session, layout: standardLayout, availability: roomAvailability,
                active: active, focused: focused, dark: cinematic || env.colorScheme == .dark,
                accent: accent, scale: env.displayScale, reduceTransparency: reduced,
                fill: UIColor(AppFill.card), border: UIColor(AppStroke.cardBorder(for: env.colorScheme, surface: surface)),
                cinematic: cinematic
            )
            showStandard(state: state).bind(config, model: viewModel, draft: draft, actions: .init(
                profile: profile, focus: focus, submit: submit,
                measured: { [state] value in
                    if state.standardHeights != value { state.standardHeights = value }
                }
            ))
        } else {
            let config = LiveRoomPortraitController.Configuration(
                roomID: roomID, availability: roomAvailability, layout: outer.safeArea, boxHeight: outer.boxHeight,
                width: outer.viewportSize.width, safeArea: outer.windowInsets,
                hasInput: content.hasInput, hasTransport: content.hasTransport, focused: focused,
                playing: controls.playing, showControls: controls.visible,
                showNetworkSpeed: PlayerStagePreferences.shared.controls.resolvedShowNetworkSpeed,
                isPlayerOwner: ownsPlayback(),
                accent: accent, scale: env.displayScale,
                reduceTransparency: reduced, reduceMotion: env.effectiveReduceMotion,
                active: active
            )
            showPortrait(state: state).bind(config, model: viewModel, draft: draft, stats: controls.stats, actions: .init(
                back: { [dismiss] in if current() { dismiss() } },
                profile: profile,
                toggle: { [player] in if ownsPlayback() { player.togglePlayPause() } },
                fullscreen: { [player] in
                    guard ownsPlayback() else { return }
                    player.requestFullscreenTransition(target: !player.isFullscreen, source: .button)
                },
                focus: focus, submit: submit,
                measured: { [state] value in
                    if state.portraitHeights != value { state.portraitHeights = value }
                }
            ))
        }
        let retryAllowed = viewModel.retryAdmission(current: current)
        let guardedNavigation = LiveRoomInlineNavigationView.guardedActions(content.navigation, current: current)
        updatePlayerOverlays(outer: outer, active: active, offline: roomAvailability.isOffline,
                             player: player, model: viewModel, navigation: guardedNavigation) {
            [weak viewModel, roomID] in
            guard retryAllowed() else { return }
            Task { @MainActor in
                guard retryAllowed(), let viewModel else { return }
                await viewModel.load(roomID: roomID, requestAdmission: current)
            }
        }
    }

    func dismantleRoom() {
        removePlayer()
        detachPage()
        unbind()
    }
}
