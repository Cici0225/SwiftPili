import SwiftUI
import UIKit

enum AccentTheme: String, CaseIterable, Identifiable {
	case bilibiliPink = "Bilibili Pink"
	case blue = "System Blue"
	case pink = "Pink"
	case green = "Green"
	case orange = "Orange"
	case red = "Red"

	static let storageKey = "accent_theme"

	var id: String { rawValue }

	var color: Color {
		switch self {
		case .bilibiliPink: Color(red: 0.984, green: 0.447, blue: 0.600)
		case .blue: Color(uiColor: .systemBlue)
		case .pink: Color(red: 0.988, green: 0.690, blue: 0.851)
		case .green: Color(red: 0.392, green: 0.745, blue: 0.490)
		case .orange: Color(red: 0.949, green: 0.616, blue: 0.294)
		case .red: Color(red: 0.906, green: 0.376, blue: 0.376)
		}
	}


	static var current: AccentTheme? {
		get {
			guard let raw = UserDefaults.standard.string(forKey: storageKey),
				  let theme = AccentTheme(rawValue: raw) else {
				return .bilibiliPink
			}
			return theme
		}
		set {
			if let newValue {
				UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
			} else {
				UserDefaults.standard.removeObject(forKey: storageKey)
			}
		}
	}
}

/// User-picked RGB accent color. When set it overrides the preset theme;
/// picking a preset clears it. The app icon never follows the accent color.
struct CustomAccentColor: Equatable, Sendable {
	var red: Double
	var green: Double
	var blue: Double

	init(red: Double, green: Double, blue: Double) {
		self.red = min(1, max(0, red))
		self.green = min(1, max(0, green))
		self.blue = min(1, max(0, blue))
	}

	init(uiColor: UIColor) {
		var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
		self.init(red: Double(r), green: Double(g), blue: Double(b))
	}

	var color: Color { Color(red: red, green: green, blue: blue) }
	var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }

	var hexString: String {
		String(format: "#%02X%02X%02X", Int((red * 255).rounded()),
			   Int((green * 255).rounded()), Int((blue * 255).rounded()))
	}

	static let redKey = "accent_custom_red"
	static let greenKey = "accent_custom_green"
	static let blueKey = "accent_custom_blue"
	static let enabledKey = "accent_custom_enabled"

	static func load(from defaults: UserDefaults = .standard) -> CustomAccentColor? {
		guard defaults.bool(forKey: enabledKey) else { return nil }
		return CustomAccentColor(red: defaults.double(forKey: redKey),
								 green: defaults.double(forKey: greenKey),
								 blue: defaults.double(forKey: blueKey))
	}

	func save(to defaults: UserDefaults = .standard) {
		defaults.set(red, forKey: Self.redKey)
		defaults.set(green, forKey: Self.greenKey)
		defaults.set(blue, forKey: Self.blueKey)
		defaults.set(true, forKey: Self.enabledKey)
	}

	static func clear(from defaults: UserDefaults = .standard) {
		defaults.set(false, forKey: enabledKey)
	}
}

enum AccentScope: String, CaseIterable, Identifiable, Sendable {
	case bottomNavigationOnly
	case controls
	case semanticAccent = "global"

	static let storageKey = "accent_scope"
	static let migrationMarkerKey = "accent_scope_migrated_v1"

	struct Migration: Equatable, Sendable {
		let effectiveScope: AccentScope
		let rewriteStoredValue: String?
		let stampMarker: Bool

		var writesToStore: Bool { rewriteStoredValue != nil || stampMarker }
	}

	static func migrationDecision(storedRaw: String?, hasMigrated: Bool) -> Migration {
		let stored = storedRaw.flatMap(AccentScope.init(rawValue:))
		guard !hasMigrated else {
			return Migration(
				effectiveScope: stored ?? .controls,
				rewriteStoredValue: nil,
				stampMarker: false
			)
		}
		if stored == .bottomNavigationOnly {
			return Migration(
				effectiveScope: .controls,
				rewriteStoredValue: AccentScope.controls.rawValue,
				stampMarker: true
			)
		}
		return Migration(
			effectiveScope: stored ?? .controls,
			rewriteStoredValue: nil,
			stampMarker: true
		)
	}

	@discardableResult
	static func resolveApplyingMigration() -> AccentScope {
		let defaults = UserDefaults.standard
		let decision = migrationDecision(
			storedRaw: defaults.string(forKey: storageKey),
			hasMigrated: defaults.bool(forKey: migrationMarkerKey)
		)
		if let rewrite = decision.rewriteStoredValue {
			defaults.set(rewrite, forKey: storageKey)
		}
		if decision.stampMarker {
			defaults.set(true, forKey: migrationMarkerKey)
		}
		return decision.effectiveScope
	}

	var id: String { rawValue }

	static let selectableCases: [AccentScope] = [.bottomNavigationOnly, .controls]

	var pickerEquivalent: AccentScope {
		self == .semanticAccent ? .controls : self
	}

	var label: String {
		switch self {
		case .bottomNavigationOnly: return String(localized: "Bottom Navigation Only")
		case .controls: return String(localized: "Controls")
		case .semanticAccent: return String(localized: "Accent Elements")
		}
	}

	var includesControls: Bool { self != .bottomNavigationOnly }

	static var current: AccentScope {
		get { resolveApplyingMigration() }
		set { persist(newValue) }
	}

	static func persist(_ scope: AccentScope) {
		let defaults = UserDefaults.standard
		defaults.set(true, forKey: migrationMarkerKey)
		defaults.set(scope.rawValue, forKey: storageKey)
	}
}

@Observable
@MainActor
final class AccentStore {
	static let shared = AccentStore()

	private(set) var theme: AccentTheme?
	private(set) var customColor: CustomAccentColor?
	private(set) var scope: AccentScope

	private init() {
		theme = AccentTheme.current
		customColor = CustomAccentColor.load()
		scope = AccentScope.current
	}

	func reload() {
		let nextTheme = AccentTheme.current
		let nextCustom = CustomAccentColor.load()
		let nextScope = AccentScope.current
		if theme != nextTheme { theme = nextTheme }
		if customColor != nextCustom { customColor = nextCustom }
		if scope != nextScope { scope = nextScope }
	}

	/// Applies and persists a custom RGB accent (nil clears back to preset).
	func setCustomColor(_ custom: CustomAccentColor?) {
		if let custom { custom.save() } else { CustomAccentColor.clear() }
		if customColor != custom { customColor = custom }
	}

	var effectiveColor: Color? { customColor?.color ?? theme?.color }

	var navigationTint: Color? { effectiveColor }

	var semanticAccent: Color {
		guard scope.includesControls, let effectiveColor else { return .accentColor }
		return effectiveColor
	}

	var contentTint: Color? {
		scope.includesControls ? effectiveColor : nil
	}

	var badgeFill: Color {
		semanticAccent
	}
}

extension View {
	@MainActor func accentContentBoundary() -> some View {
		tint(AccentStore.shared.contentTint)
	}
}

struct SettingsIcon: View {
	let symbol: String
	var tint: Color?

	var body: some View {
		Image(systemName: symbol)
			.foregroundStyle(tint ?? Color.secondary)
	}
}

enum HomeLayoutMode: String, CaseIterable, Identifiable {
	case grid
	case list

	static let storageKey = "home_layout_mode_v2"
	static let showsHeroKey = "home_shows_leading_video"

	var id: String { rawValue }

	var label: LocalizedStringKey {
		switch self {
		case .list: "List"
		case .grid: "Grid"
		}
	}

	var icon: String {
		switch self {
		case .list: "rectangle.grid.1x2"
		case .grid: "square.grid.2x2"
		}
	}
}

enum AppearanceMode: String, CaseIterable, Identifiable {
	case system
	case light
	case dark

	static let storageKey = "appearance_mode"

	var id: String { rawValue }

	var label: LocalizedStringKey {
		switch self {
		case .system: "Follow System"
		case .light: "Light"
		case .dark: "Dark"
		}
	}

	var icon: String {
		switch self {
		case .system: "circle.lefthalf.filled"
		case .light: "sun.max.fill"
		case .dark: "moon.fill"
		}
	}

	var colorScheme: ColorScheme? {
		switch self {
		case .system: nil
		case .light: .light
		case .dark: .dark
		}
	}
}

extension Color {
	@MainActor static var biliAccent: Color { AccentStore.shared.semanticAccent }

	static var imagePlaceholder: Color { Color(uiColor: .secondarySystemFill) }

	static var imagePlaceholderOpaque: Color { Color(uiColor: .secondarySystemBackground) }
}

extension ShapeStyle where Self == Color {
	@MainActor static var biliAccent: Color { AccentStore.shared.semanticAccent }
}

extension UIColor {
	@MainActor static var biliAccent: UIColor { UIColor(AccentStore.shared.semanticAccent) }
}
