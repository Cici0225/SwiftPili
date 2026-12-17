import Combine
import Foundation
import UIKit

/// Pure planned playback effect produced by a hardware keyboard shortcut.
enum PlayerKeyboardActionEffect: Equatable, Sendable {
    case none
    case togglePlayPause
    case seek(delta: TimeInterval, target: TimeInterval)
    case setFullscreen(Bool)
    case setDanmakuEnabled(Bool)
    case setUserMute(Bool)
}

/// Resolves and executes global playback keyboard commands against `PlayerViewModel`.
enum PlayerKeyboardShortcutExecutor {
    static func canExecutePlaybackAction(
        isPlayerActive: Bool,
        isTextInputActive: Bool,
        isDanmakuComposerPresented: Bool
    ) -> Bool {
        isPlayerActive && !isTextInputActive && !isDanmakuComposerPresented
    }

    static func resolve(
        action: AppKeyboardAction,
        currentTime: TimeInterval,
        duration: TimeInterval,
        isSeekable: Bool,
        isPlaybackEnded: Bool,
        isFullscreen: Bool,
        supportsDanmakuControls: Bool,
        isDanmakuEnabled: Bool,
        isUserMuted: Bool,
        seekStepSeconds: TimeInterval = PlayerKeyboardShortcutPolicy.seekStepSeconds
    ) -> PlayerKeyboardActionEffect {
        switch action {
        case .togglePlayPause:
            return .togglePlayPause

        case .seekBackward:
            let delta = -abs(seekStepSeconds)
            guard let target = PlayerKeyboardShortcutPolicy.clampedSeekTarget(
                currentTime: currentTime,
                delta: delta,
                duration: duration,
                isSeekable: isSeekable,
                isPlaybackEnded: isPlaybackEnded
            ) else {
                return .none
            }
            return .seek(delta: delta, target: target)

        case .seekForward:
            let delta = abs(seekStepSeconds)
            guard let target = PlayerKeyboardShortcutPolicy.clampedSeekTarget(
                currentTime: currentTime,
                delta: delta,
                duration: duration,
                isSeekable: isSeekable,
                isPlaybackEnded: isPlaybackEnded
            ) else {
                return .none
            }
            return .seek(delta: delta, target: target)

        case .toggleFullscreen:
            return .setFullscreen(!isFullscreen)

        case .toggleDanmaku:
            guard supportsDanmakuControls else { return .none }
            return .setDanmakuEnabled(!isDanmakuEnabled)

        case .toggleMute:
            return .setUserMute(!isUserMuted)

        case .selectTab, .openSearch, .refreshCurrent, .navigateBack:
            return .none
        }
    }

    @MainActor
    @discardableResult
    static func execute(
        _ action: AppKeyboardAction,
        on player: PlayerViewModel,
        defaults: UserDefaults = .standard
    ) -> PlayerKeyboardActionEffect {
        let effect = resolve(
            action: action,
            currentTime: player.displayTime,
            duration: player.duration,
            isSeekable: player.mode.isSeekable,
            isPlaybackEnded: player.playbackEnded,
            isFullscreen: player.isFullscreen,
            supportsDanmakuControls: player.supportsDanmakuControls,
            isDanmakuEnabled: DanmakuFeatureGate.isEnabled(defaults),
            isUserMuted: player.muteAuthority.holds(.userMute)
        )

        switch effect {
        case .none:
            break
        case .togglePlayPause:
            player.togglePlayPause()
        case .seek(let delta, let target):
            player.seek(to: target)
            PlayerKeyboardHUD.seek(delta: delta, target: target).post()
        case .setFullscreen(let targetFullscreen):
            player.requestFullscreenTransition(target: targetFullscreen, source: .button)
        case .setDanmakuEnabled(let enabled):
            defaults.set(enabled, forKey: DanmakuFeatureGate.defaultsKey)
        case .setUserMute(let muted):
            player.setMute(.userMute, muted)
            PlayerKeyboardHUD.mute(muted).post()
        }

        return effect
    }
}

// The surface controls command admission; the existing commands controller owns focus.
final class PlayerKeyboardBusView: UIView {
    private let id = UUID()
    private var bus: AppKeyboardCommandBus?
    private var player: PlayerViewModel?
    private var subscription: AnyCancellable?

    func configure(active: Bool, player: PlayerViewModel, bus: AppKeyboardCommandBus) {
        guard active else { detach(); return }
        if self.bus !== bus || self.player !== player { detach() }
        self.bus = bus
        self.player = player
        registerIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { unregister() } else { registerIfNeeded() }
    }

    private func registerIfNeeded() {
        guard window != nil, subscription == nil, let bus, let player else { return }
        bus.registerActivePlayer(id)
        subscription = bus.actions.sink { [weak self, weak bus, weak player] action in
            guard let self, let bus, let player, self.bus === bus, self.player === player,
                  self.window != nil, action.isPlaybackAction,
                  PlayerKeyboardShortcutExecutor.canExecutePlaybackAction(
                    isPlayerActive: self.subscription != nil, isTextInputActive: bus.isTextInputActive,
                    isDanmakuComposerPresented: player.fullscreenDanmakuComposerPresented
                  ) else { return }
            PlayerKeyboardShortcutExecutor.execute(action, on: player)
        }
    }

    private func unregister() {
        subscription?.cancel()
        subscription = nil
        bus?.unregisterActivePlayer(id)
    }

    func detach() {
        unregister()
        bus = nil
        player = nil
    }
}
