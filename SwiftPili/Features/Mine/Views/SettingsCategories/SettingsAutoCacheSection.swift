import Foundation

extension SettingsCategoryController {
	func autoCacheSection(service: AutoCacheService = .shared) -> SettingsFormSection {
		let enabled = service.isEnabled
		let count = service.creators.count
		func minutes(_ value: Int) -> String {
			value == 0 ? String(localized: "No Limit") : String(localized: "Up to \(value) min")
		}
		func days(_ value: Int) -> String {
			value == 0 ? String(localized: "Keep") : String(localized: "After \(value) days")
		}
		return SettingsFormSection(String(localized: "Auto-Cache New Uploads"), [
			.init(String(localized: "Auto-Cache Followed Creators"), "arrow.down.circle.dotted", .toggle(enabled) {
				service.isEnabled = $0
			}),
			.init(String(localized: "Selected Creators"), "person.2", value: String(count), .text),
			.init(String(localized: "Wi-Fi Only"), "wifi", enabled: enabled, .toggle(service.wifiOnly) {
				service.wifiOnly = $0
			}),
			.menu(String(localized: "Per Check"), "number", values: AutoCacheService.maxPerRunChoices,
				  selected: service.maxPerRun, label: { String(localized: "\($0) videos") }, enabled: enabled) {
				service.maxPerRun = $0
			},
			.menu(String(localized: "Video Length"), "clock", values: AutoCacheService.maxMinutesChoices,
				  selected: service.maxMinutes, label: minutes, enabled: enabled) { service.maxMinutes = $0 },
			.menu(String(localized: "Delete Auto-Cached Videos"), "trash.circle", values: AutoCacheService.retentionChoices,
				  selected: service.retentionDays, label: days, enabled: enabled) { service.retentionDays = $0 },
			.init(String(localized: "Remove All Creators"), "person.crop.circle.badge.minus", enabled: count > 0,
				  .destructive { service.removeAllCreators() }),
		])
	}
}
