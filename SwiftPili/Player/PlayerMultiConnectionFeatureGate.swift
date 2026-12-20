import Foundation

enum MultiConnectionPreset: String, CaseIterable, Sendable {
	case aggressive, standard, gentle

	static let defaultsKey = "multi_connection_preset"

	static func load(defaults: UserDefaults = .standard) -> Self {
		Self(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .standard
	}

	func save(defaults: UserDefaults = .standard) {
		defaults.set(rawValue, forKey: Self.defaultsKey)
	}

	var label: String {
		switch self {
		case .aggressive: String(localized: "Aggressive")
		case .standard: String(localized: "Standard")
		case .gentle: String(localized: "Gentle")
		}
	}

	var requestLimits: (start: Int, maximum: Int) {
		switch self {
		case .aggressive: (16, 32)
		case .standard: (8, 32)
		case .gentle: (4, 8)
		}
	}
}

enum MultiConnectionFeatureGate {
	static let defaultsKey = "multi_connection_enabled"
	static let cellularDefaultsKey = "multi_connection_cellular_enabled"
	static let environmentKey = "PATHA_MULTI_CONNECTION"
	static let processEnvironment = ProcessInfo.processInfo.environment

	static func isEnabled(
		defaults: UserDefaults = .standard,
		environment: [String: String] = processEnvironment
	) -> Bool {
		defaults.bool(forKey: defaultsKey)
			&& processEnabled(environment: environment)
	}

	static func processEnabled(environment: [String: String] = processEnvironment) -> Bool {
		let helperPermitted = environment[environmentKey] != "0"
		let storePermitted = !ExperimentalSettingsPolicy.diagnosticsEnabled || environment["PATHA_BYTE_CACHE"] != "0"
		return helperPermitted && storePermitted
	}

	static func cellularEnabled(defaults: UserDefaults = .standard) -> Bool {
		defaults.bool(forKey: cellularDefaultsKey)
	}
}
