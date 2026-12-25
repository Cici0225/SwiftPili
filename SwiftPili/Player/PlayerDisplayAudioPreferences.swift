import Foundation
import Observation
import UIKit

/// Five picture adjustments applied in the post-processor color path.
/// Defaults are identity; ranges match the Display & Audio sliders.
struct VideoColorAdjustments: Equatable, Sendable {
	var brightness: Double = 0 // -0.5...0.5, identity 0
	var contrast: Double = 1 // 0.5...1.5, identity 1
	var saturation: Double = 1 // 0...2, identity 1
	var hueDegrees: Double = 0 // -180...180, identity 0
	var gamma: Double = 1 // 0.5...2, identity 1

	static let identity = VideoColorAdjustments()

	var isIdentity: Bool { normalized == .identity }

	var normalized: VideoColorAdjustments {
		VideoColorAdjustments(
			brightness: Self.clamp(brightness, -0.5 ... 0.5, fallback: 0),
			contrast: Self.clamp(contrast, 0.5 ... 1.5, fallback: 1),
			saturation: Self.clamp(saturation, 0 ... 2, fallback: 1),
			hueDegrees: Self.clamp(hueDegrees, -180 ... 180, fallback: 0),
			gamma: Self.clamp(gamma, 0.5 ... 2, fallback: 1)
		)
	}

	private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
		guard value.isFinite else { return fallback }
		return min(range.upperBound, max(range.lowerBound, value))
	}
}

/// Persisted picture adjustments + audio delay (±2000 ms; positive means
/// audio is presented later relative to video).
@MainActor
@Observable
final class PlayerDisplayAudioPreferences {
	static let shared = PlayerDisplayAudioPreferences()

	static let audioDelayRangeMs = -2000 ... 2000

	private enum Keys {
		static let brightness = "player.displayAudio.brightness"
		static let contrast = "player.displayAudio.contrast"
		static let saturation = "player.displayAudio.saturation"
		static let hueDegrees = "player.displayAudio.hueDegrees"
		static let gamma = "player.displayAudio.gamma"
		static let audioDelayMs = "player.displayAudio.audioDelayMs"
	}

	@ObservationIgnored private let defaults: UserDefaults

	var colorAdjustments: VideoColorAdjustments {
		didSet {
			let value = colorAdjustments.normalized
			if value != colorAdjustments {
				colorAdjustments = value
				return
			}
			defaults.set(value.brightness, forKey: Keys.brightness)
			defaults.set(value.contrast, forKey: Keys.contrast)
			defaults.set(value.saturation, forKey: Keys.saturation)
			defaults.set(value.hueDegrees, forKey: Keys.hueDegrees)
			defaults.set(value.gamma, forKey: Keys.gamma)
		}
	}

	var audioDelayMs: Int {
		didSet {
			let clamped = min(Self.audioDelayRangeMs.upperBound,
							  max(Self.audioDelayRangeMs.lowerBound, audioDelayMs))
			if clamped != audioDelayMs {
				audioDelayMs = clamped
				return
			}
			defaults.set(clamped, forKey: Keys.audioDelayMs)
		}
	}

	var audioDelaySeconds: TimeInterval { TimeInterval(audioDelayMs) / 1000 }

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		func stored(_ key: String, _ fallback: Double) -> Double {
			defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
		}
		colorAdjustments = VideoColorAdjustments(
			brightness: stored(Keys.brightness, 0),
			contrast: stored(Keys.contrast, 1),
			saturation: stored(Keys.saturation, 1),
			hueDegrees: stored(Keys.hueDegrees, 0),
			gamma: stored(Keys.gamma, 1)
		).normalized
		audioDelayMs = min(Self.audioDelayRangeMs.upperBound,
						   max(Self.audioDelayRangeMs.lowerBound, defaults.integer(forKey: Keys.audioDelayMs)))
	}

	func reset() {
		colorAdjustments = .identity
		audioDelayMs = 0
	}
}

extension PlayerFormSection {
	/// Display & Audio sliders: five picture parameters + audio delay.
	static func displayAudio(
		player: PlayerViewModel,
		preferences prefs: PlayerDisplayAudioPreferences = .shared
	) -> [Self] {
		func apply(_ edit: (inout VideoColorAdjustments) -> Void) {
			var next = prefs.colorAdjustments
			edit(&next)
			prefs.colorAdjustments = next
			player.applyDisplayAudioPreferences()
		}
		func percent(_ value: Float) -> String { String(format: "%+.0f", value) }
		let color = prefs.colorAdjustments
		let picture: [PlayerFormRow] = [
			.init(title: "亮度", symbol: "sun.max", identifier: "player.displayAudio.brightness",
				  control: .adjustment(Float(color.brightness * 100), -50 ... 50, 1, stepper: false, percent) { value in
					  apply { $0.brightness = Double(value) / 100 }
				  }),
			.init(title: "对比度", symbol: "circle.lefthalf.filled", identifier: "player.displayAudio.contrast",
				  control: .adjustment(Float((color.contrast - 1) * 100), -50 ... 50, 1, stepper: false, percent) { value in
					  apply { $0.contrast = 1 + Double(value) / 100 }
				  }),
			.init(title: "饱和度", symbol: "paintpalette", identifier: "player.displayAudio.saturation",
				  control: .adjustment(Float((color.saturation - 1) * 100), -100 ... 100, 1, stepper: false, percent) { value in
					  apply { $0.saturation = 1 + Double(value) / 100 }
				  }),
			.init(title: "色调", symbol: "camera.filters", identifier: "player.displayAudio.hue",
				  control: .adjustment(Float(color.hueDegrees), -180 ... 180, 5, stepper: false,
									   { String(format: "%+.0f°", $0) }) { value in
					  apply { $0.hueDegrees = Double(value) }
				  }),
			.init(title: "伽马", symbol: "waveform.path.ecg", identifier: "player.displayAudio.gamma",
				  control: .adjustment(Float((color.gamma - 1) * 100), -50 ... 100, 1, stepper: false, percent) { value in
					  apply { $0.gamma = 1 + Double(value) / 100 }
				  }),
		]
		let audio: [PlayerFormRow] = [
			.init(title: "音频延迟", symbol: "speaker.wave.2", identifier: "player.displayAudio.audioDelay",
				  control: .adjustment(Float(prefs.audioDelayMs), -2000 ... 2000, 50, stepper: false,
									   { String(format: "%+.0f ms", $0) }) { value in
					  prefs.audioDelayMs = Int(value.rounded())
					  player.applyDisplayAudioPreferences()
				  }),
		]
		let reset: [PlayerFormRow] = [
			.init(title: "重置画面与音效", symbol: "arrow.counterclockwise",
				  enabled: !color.isIdentity || prefs.audioDelayMs != 0,
				  control: .button {
					  prefs.reset()
					  player.applyDisplayAudioPreferences()
				  }),
		]
		return [
			Self(title: "画面", rows: picture),
			Self(title: "音频", footer: "正值表示声音延后，负值表示声音提前。", rows: audio),
			Self(rows: reset),
		]
	}
}
