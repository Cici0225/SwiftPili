import Foundation
import UIKit

// Fullscreen more-menu extras (v5): manual PiP, video notes, save cover,
// playback address, volume boost. Material/style stays original.
extension PlayerViewModel {

	func startManualPictureInPicture() {
		if backend.isPiPActive {
			backend.stopPiP()
		} else {
			backend.startPiP()
		}
	}

	func setVolumeBoost(_ value: Float) {
		let clamped = max(1, min(value, 2))
		volumeBoost = clamped
		backend.volume = clamped
		showNotice(String(localized: "Volume Boost") + " \(Int(clamped * 100))%")
	}

	func saveCoverToPhotos() {
		CoverPhotoSaver.save(urlString: nowPlayingMeta?.cover) { [weak self] ok in
			self?.showNotice(ok
				? String(localized: "Cover saved to Photos")
				: String(localized: "Failed to save cover"))
		}
	}

	func copyPlaybackAddress() {
		guard let url = currentURL else {
			showNotice(String(localized: "Playback address unavailable"))
			return
		}
		UIPasteboard.general.string = url.absoluteString
		showNotice(String(localized: "Playback address copied"))
	}

	// MARK: - Video notes (public notes for this archive)

	private struct NoteListResult: Decodable {
		struct Item: Decodable {
			let noteID: Int?
			let title: String?
			let summary: String?
			enum CodingKeys: String, CodingKey {
				case noteID = "note_id"
				case title, summary
			}
		}
		let list: [Item]?
	}

	func openVideoNotes() {
		guard let aid = currentAid, aid > 0 else {
			showNotice(String(localized: "No notes for this video"))
			return
		}
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				let result = try await BiliAPIClient.shared.request(
					BiliEndpoint(
						path: "/x/note/publish/list/archive",
						params: ["oid": String(aid), "oid_type": "0"], signType: .none
					),
					type: NoteListResult.self
				)
				let notes = result.list ?? []
				guard !notes.isEmpty else {
					showNotice(String(localized: "No notes for this video"))
					return
				}
				presentNotePicker(notes)
			} catch {
				showNotice(String(localized: "Failed to load notes"))
			}
		}
	}

	private func presentNotePicker(_ notes: [NoteListResult.Item]) {
		guard let presenter = Self.topViewController() else { return }
		let sheet = UIAlertController(
			title: String(localized: "Video Notes"), message: nil, preferredStyle: .actionSheet)
		for note in notes.prefix(20) {
			let title = [note.title, note.summary]
				.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
				.first { !$0.isEmpty } ?? String(localized: "Video Notes")
			sheet.addAction(UIAlertAction(title: String(title.prefix(60)), style: .default) { [weak self] _ in
				guard let noteID = note.noteID else { return }
				self?.presentNoteDetail(noteID: noteID, fallback: note.summary ?? title)
			})
		}
		sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
		if let popover = sheet.popoverPresentationController {
			popover.sourceView = presenter.view
			popover.sourceRect = CGRect(
				x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
		}
		presenter.present(sheet, animated: true)
	}

	private func presentNoteDetail(noteID: Int, fallback: String) {
		Task { @MainActor [weak self] in
			guard let self else { return }
			var text = fallback
			if let data = try? await BiliAPIClient.shared.requestRaw(
				BiliEndpoint(path: "/x/note/publish/info", params: ["note_id": String(noteID)], signType: .none)
			), let extracted = Self.extractNoteText(from: data), !extracted.isEmpty {
				text = extracted
			}
			guard let presenter = Self.topViewController() else { return }
			let alert = UIAlertController(
				title: String(localized: "Video Notes"),
				message: String(text.prefix(4000)),
				preferredStyle: .alert)
			alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
			presenter.present(alert, animated: true)
		}
	}

	/// Note detail payloads vary; pull the longest readable string field.
	private static func extractNoteText(from data: Data) -> String? {
		guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
		var best: String?
		func walk(_ value: Any) {
			switch value {
			case let dict as [String: Any]:
				for (key, child) in dict {
					if ["content", "summary", "title"].contains(key),
					   let string = child as? String,
					   string.count > (best?.count ?? 0) {
						best = string
					}
					walk(child)
				}
			case let array as [Any]:
				array.forEach(walk)
			default:
				break
			}
		}
		walk(root)
		return best
	}

	private static func topViewController() -> UIViewController? {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		var top = scenes.flatMap(\.windows).first { $0.isKeyWindow }?.rootViewController
		while let presented = top?.presentedViewController {
			top = presented
		}
		return top
	}
}
