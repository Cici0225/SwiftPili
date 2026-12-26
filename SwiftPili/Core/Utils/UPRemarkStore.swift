import Foundation
import Observation

/// Locally stored remarks (备注) for uploaders, keyed by mid.
///
/// Remarks are a purely local display aid: they never leave the device and do
/// not change the uploader's real name anywhere data is sent or stored
/// elsewhere. Display sites opt in via `displayName(mid:name:)`, which
/// renders `备注（原名）` when a remark exists and the original name otherwise.
@MainActor
@Observable
final class UPRemarkStore {
	static let shared = UPRemarkStore()

	nonisolated private static let defaultsKey = "upRemarksByMid"

	/// mid (as string) -> remark text.
	private(set) var remarks: [String: String]
	/// Bumped on every change so revision-based feeds can fold remark edits
	/// into their own revision and rebuild rows.
	private(set) var revision: UInt64 = 0

	@ObservationIgnored private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		let stored = defaults.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
		remarks = stored.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
	}

	func remark(forMid mid: Int) -> String? {
		guard mid > 0 else { return nil }
		return remarks[String(mid)]
	}

	/// `备注（原名）` when a remark is set for `mid`, otherwise `name` unchanged.
	func displayName(mid: Int?, name: String) -> String {
		guard let mid, let remark = remark(forMid: mid) else { return name }
		return "\(remark)（\(name)）"
	}

	nonisolated static func displayName(mid: Int?, name: String) -> String {
		guard let mid, mid > 0,
			  let stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String],
			  let remark = stored[String(mid)]?.trimmingCharacters(in: .whitespacesAndNewlines),
			  !remark.isEmpty else { return name }
		return "\(remark)（\(name)）"
	}

	/// Sets the remark for `mid`. A nil, empty, or whitespace-only remark
	/// removes any existing remark.
	func setRemark(_ remark: String?, forMid mid: Int) {
		guard mid > 0 else { return }
		let trimmed = remark?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		let key = String(mid)
		guard remarks[key] != (trimmed.isEmpty ? nil : trimmed) else { return }
		if trimmed.isEmpty {
			remarks.removeValue(forKey: key)
		} else {
			remarks[key] = trimmed
		}
		persist()
		revision &+= 1
	}

	func removeRemark(forMid mid: Int) {
		setRemark(nil, forMid: mid)
	}

	private func persist() {
		if remarks.isEmpty {
			defaults.removeObject(forKey: Self.defaultsKey)
		} else {
			defaults.set(remarks, forKey: Self.defaultsKey)
		}
	}
}
