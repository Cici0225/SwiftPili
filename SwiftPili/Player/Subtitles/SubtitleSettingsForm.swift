import UIKit

extension PlayerFormSection {
    static func subtitleDefaults(player: PlayerViewModel, preferences prefs: SubtitleStylePreferences = .shared) -> [Self] {
        var defaults = [PlayerFormRow(title: String(localized: "Auto Cloud Subtitles"), symbol: "captions.bubble",
            identifier: "settings.subtitles.autoEnableCloud", control: .toggle(prefs.autoEnableCloudSubtitles) {
                prefs.autoEnableCloudSubtitles = $0
            })]
        if prefs.autoEnableCloudSubtitles {
            defaults.append(.menu(String(localized: "Primary Language"), symbol: "globe",
                identifier: "settings.subtitles.primaryLanguage", values: SubtitlePreferredLanguage.allCases,
                selected: prefs.preferredPrimaryLanguage, label: \.label) { prefs.preferredPrimaryLanguage = $0 })
            defaults.append(.menu(String(localized: "Secondary Language"), symbol: "captions.bubble.fill",
                identifier: "settings.subtitles.secondaryLanguage", values: SubtitlePreferredSecondaryLanguage.allCases,
                selected: prefs.preferredSecondaryLanguage, label: \.label) { prefs.preferredSecondaryLanguage = $0 })
        }
        defaults.append(.menu(String(localized: "Live Speech"), symbol: "waveform", identifier: "settings.subtitles.autoSpeechMode",
            values: SubtitleAutoSpeechMode.allCases, selected: prefs.autoSpeechMode, label: \.label) { prefs.autoSpeechMode = $0 })
        let translation: [PlayerFormRow] = [
            .init(title: String(localized: "Offline Translation"), symbol: "translate", identifier: "settings.subtitles.autoTranslate",
                  enabled: player.supportsAutoSubtitleTranslation, control: .toggle(prefs.autoTranslateEnabled) { enabled in
                prefs.autoTranslateEnabled = enabled
                if player.hasAnyActiveSubtitle || player.isAutoTranslationEnabled != enabled {
                    player.setAutoSubtitleTranslationEnabled(enabled)
                }
            }),
            .menu(String(localized: "Target Language"), symbol: "character.bubble", identifier: "settings.subtitles.translationTarget",
                  values: SubtitleTranslationTargetLanguage.allCases, selected: prefs.translationTargetLanguage, label: \.label,
                  enabled: player.supportsAutoSubtitleTranslation) { player.setSubtitleTranslationTargetLanguage($0) },
            .menu(String(localized: "Recognition Language"), symbol: "mic", identifier: "settings.subtitles.speechLocale",
                  values: SpeechSubtitleLocale.allCases, selected: prefs.speechLocale, label: \.label) { player.setSpeechSubtitleLocale($0) }
        ]
        return [Self(title: String(localized: "Default Subtitles"), rows: defaults),
                Self(title: String(localized: "Translation & Speech"), rows: translation),
                .subtitleAppearance(preferences: prefs, inPlayer: false)]
    }

    static func subtitleAppearance(preferences prefs: SubtitleStylePreferences, inPlayer: Bool) -> Self {
        typealias Prefs = SubtitleStylePreferences
        var rows: [PlayerFormRow] = [
            .menu(String(localized: "Font Size"), symbol: "textformat.size",
                  identifier: inPlayer ? "player.subtitles.styleAndDefaults" : nil,
                  values: SubtitleFontSizeScale.allCases, selected: prefs.fontSizeScale, label: \.label) {
                prefs.fontSizeScale = $0
            },
            .menu(String(localized: "Background Style"), symbol: "rectangle.inset.filled",
                  values: SubtitleBackgroundStyle.allCases, selected: prefs.backgroundStyle, label: \.label) {
                prefs.backgroundStyle = $0
            }
        ]
        if prefs.backgroundStyle == .translucentBox {
            rows.append(.init(title: String(localized: "Background Opacity"), control: .adjustment(
                Float(prefs.backgroundOpacity * 100), Float(Prefs.minBackgroundOpacity * 100)...Float(Prefs.maxBackgroundOpacity * 100),
                5, stepper: inPlayer, { "\(Int($0.rounded()))%" }) { prefs.backgroundOpacity = Double($0) / 100 }))
        }
        rows.append(.init(title: String(localized: "Bottom Offset"), control: .adjustment(
            Float(prefs.bottomOffset), Float(Prefs.minBottomOffset)...Float(Prefs.maxBottomOffset),
            inPlayer ? 4 : 2, stepper: inPlayer, { "\(Int($0.rounded())) pt" }) { prefs.bottomOffset = Double($0) }))
        let isDefault = prefs.fontSizeScale == .standard && prefs.backgroundStyle == .translucentBox
            && abs(prefs.backgroundOpacity - Prefs.defaultBackgroundOpacity) < 0.005
            && abs(prefs.bottomOffset - Prefs.defaultBottomOffset) < 0.5
        rows.append(.init(title: String(localized: "Reset Appearance"), symbol: "arrow.counterclockwise",
            enabled: !inPlayer || !isDefault, control: .button {
                if inPlayer { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                prefs.resetAppearanceToDefaults()
            }))
        return Self(title: String(localized: "Appearance"), rows: rows)
    }
}
