import Foundation
import UIKit

struct AppBuildInfo: Sendable {
	let displayName: String
	let version: String?
	let build: String?
	let gitCommit: String?
	let gitDirty: Bool?
	let buildDate: Date?
	let iconFileStems: [String]

	static let current = AppBuildInfo(info: Bundle.main.infoDictionary ?? [:])

	private init(info: [String: Any]) {
		displayName = info["CFBundleDisplayName"] as? String
			?? info["CFBundleName"] as? String
			?? "Pilift"
		version = info["CFBundleShortVersionString"] as? String
		build = info["CFBundleVersion"] as? String

		let commit = info["SPBuildGitCommit"] as? String
		gitCommit = (commit?.isEmpty == false && commit != "unknown") ? commit : nil
		gitDirty = gitCommit == nil ? nil : info["SPBuildGitDirty"] as? Bool
		buildDate = (info["SPBuildDate"] as? String).flatMap {
			try? Date($0, strategy: .iso8601)
		}

		// Never pass Icon Composer icon names to UIImage(named:); it asserts when the .icon has no flat image.
		let icons = info["CFBundleIcons"] as? [String: Any]
		let primaryIcon = icons?["CFBundlePrimaryIcon"] as? [String: Any]
		iconFileStems = ((primaryIcon?["CFBundleIconFiles"] as? [String]) ?? []).reversed()
	}

	/// The app icon is fixed and never follows the accent theme.
	static func safeAppIconImage(
		isDark: Bool,
		side: CGFloat = 264
	) -> UIImage {
		SwiftPiliBrandArt.appIconImage(
			side: side,
			accent: UIColor(AccentTheme.bilibiliPink.color),
			isDark: isDark
		)
	}
}
