import Foundation

extension SettingsCategoryController {
    func hapticsSections() -> [SettingsFormSection] {
        var sections: [SettingsFormSection] = []
        var enhancements: [SettingsFormRow] = []
        if experiments.isAllowed(.equalizer) {
            enhancements.append(.init(String(localized: "Equalizer"), "slider.vertical.3",
                value: PlayerEqualizerDisplay.summary(for: PlayerViewModel.shared.equalizerConfiguration), .link(.equalizer)))
        }
        if experiments.isAllowed(.videoEnhancement) {
            enhancements.append(.init(String(localized: "Video Enhancement"), "sparkles.tv",
                                      value: SettingsHubSummary().videoEnhancementSummary, .link(.enhancement)))
        }
        if !enhancements.isEmpty { sections.append(.init(String(localized: "Audio & Video Enhancement"), enhancements)) }
        let haptics = PlayerHapticsManager.shared
        sections.append(.init(String(localized: "Haptics"), [
            .init(String(localized: "Haptic Feedback"), "iphone.radiowaves.left.and.right", .toggle(haptics.interactionHapticsEnabled) {
                PlayerPlaybackPreferences.interactionHapticsEnabled = $0
                haptics.interactionHapticsEnabled = $0
                if let player = PlayerViewModel.existingShared { haptics.syncPlaybackState(player: player) }
            }),
            .init(String(localized: "Dynamic Video Haptics"), "waveform.path", .toggle(haptics.dynamicVideoHapticsEnabled) {
                PlayerPlaybackPreferences.dynamicVideoHapticsEnabled = $0
                haptics.dynamicVideoHapticsEnabled = $0
                if let player = PlayerViewModel.existingShared { haptics.syncPlaybackState(player: player) }
            }),
        ]))
        return sections
    }
}
