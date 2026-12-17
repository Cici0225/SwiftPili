import Foundation

extension SettingsCategoryController {
    func overlaySections() -> [SettingsFormSection] {
        let subtitles = SubtitleStylePreferences.shared.hasAutoSubtitleBehaviorEnabled
            ? String(localized: "Auto") : String(localized: "Manual")
        return [.init(String(localized: "Overlays"), [
            .init(String(localized: "Danmaku"), "bubble.left.and.text.bubble.right",
                  value: SettingsFormRow.onOff(DanmakuFeatureGate.isEnabled()), .link(.danmaku)),
            .init(String(localized: "Subtitles"), "captions.bubble", value: subtitles, .link(.subtitles)),
            .init(String(localized: "SponsorBlock"), "shield.lefthalf.filled",
                  value: SettingsFormRow.onOff(SponsorBlockManager.shared.isEnabled), .link(.sponsorBlock)),
        ])]
    }
}
