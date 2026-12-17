import UIKit

extension SettingsCategoryController {
    func appearanceSections() -> [SettingsFormSection] {
        let defaults = UserDefaults.standard
        let theme = AccentStore.shared.theme
        let appearance = SettingsFormSection(String(localized: "Theme & Appearance"), [
            .menu(String(localized: "Appearance Mode"), "circle.lefthalf.filled", values: AppearanceMode.allCases,
                  selected: SettingsHubSummary().appearanceMode, label: SettingsHubSummary.appearanceLabel) {
                defaults.set($0.rawValue, forKey: AppearanceMode.storageKey)
            },
            .init(String(localized: "Color"), "paintpalette",
                  value: theme.map { String(localized: String.LocalizationValue($0.rawValue)) } ?? String(localized: "System (accent)"),
                  .link(.colors)),
            .init(String(localized: "Ambient Mode"), "sun.haze", .toggle(experiments.ambientModeEnabled) { [experiments] in
                _ = experiments.setAmbientModeEnabled($0)
            }),
        ])
        let layout = HomeLayoutMode(rawValue: defaults.string(forKey: HomeLayoutMode.storageKey) ?? "") ?? .grid
        var feed: [SettingsFormRow] = [
            .menu(String(localized: "Homepage Layout"), "square.grid.2x2", values: HomeLayoutMode.allCases, selected: layout,
                  label: { $0 == .grid ? String(localized: "Grid") : String(localized: "List") }) {
                defaults.set($0.rawValue, forKey: HomeLayoutMode.storageKey)
            },
            .preference(String(localized: "Show Large First Video Card"), "rectangle.topthird.inset.filled",
                        key: HomeLayoutMode.showsHeroKey, fallback: true),
            .init(String(localized: "Customize Home Channels"), "slider.horizontal.3",
                  value: String(format: String(localized: "%lld visible"), HomeChannelPreferences.shared.visibleSections.count),
                  .link(.channels)),
        ]
        if DeviceCapability.supportsPadDetailSplit {
            feed.append(.menu(String(localized: "iPad Detail Layout"), "rectangle.split.2x1", values: [false, true],
                              selected: defaults.bool(forKey: DetailStagePreferences.startsInStageKey),
                              label: { $0 ? String(localized: "Direct Stage") : String(localized: "Hero First") }) {
                defaults.set($0, forKey: DetailStagePreferences.startsInStageKey)
            })
        }
        feed.append(.menu(String(localized: "Cover Aspect"), "rectangle.on.rectangle", values: CoverAspect.allCases,
                          selected: CoverAspect.current, label: \.label) {
            CoverAspect.current = $0
            CoverPresentationStore.shared.reload()
        })
        feed.append(.menu(String(localized: "Cover Display"), "aspectratio", values: CoverDisplayMode.allCases,
                          selected: CoverDisplayMode.current, label: \.label) {
            CoverDisplayMode.current = $0
            CoverPresentationStore.shared.reload()
        })
        let style = ShareCardStyle(rawValue: defaults.string(forKey: "share_card_style") ?? "") ?? .ambientDark
        let share = SettingsFormSection(String(localized: "Share Card"), [
            .menu(String(localized: "Share Card Style"), "rectangle.portrait.on.rectangle.portrait.angled",
                  values: ShareCardStyle.allCases, selected: style,
                  label: { $0 == .ambientDark ? String(localized: "Dark Glow") : String(localized: "Light Card") }) {
                defaults.set($0.rawValue, forKey: "share_card_style")
            },
            .preference(String(localized: "Include Intro on Share Card"), "text.alignleft", key: "share_card_includes_desc", fallback: true),
        ])
        return [appearance, .init(String(localized: "Feed & Layout"), feed), share]
    }
}
