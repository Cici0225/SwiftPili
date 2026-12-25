import Foundation
import Photos
import UIKit

/// Downloads a video cover at original size and saves it to Photos.
/// Shared by the home long-press menu and the fullscreen more menu.
@MainActor
enum CoverPhotoSaver {
	static func save(urlString: String?, onResult: @escaping @MainActor (Bool) -> Void) {
		guard let urlString, !urlString.isEmpty,
			  let url = URL(string: urlString.hasPrefix("//") ? "https:" + urlString : urlString)
		else {
			onResult(false)
			return
		}
		Task { @MainActor in
			do {
				var request = URLRequest(url: url)
				request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
				let (data, response) = try await URLSession.shared.data(for: request)
				guard (response as? HTTPURLResponse)?.statusCode == 200,
					  UIImage(data: data) != nil else {
					onResult(false)
					return
				}
				let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
				guard status == .authorized || status == .limited else {
					onResult(false)
					return
				}
				try await PHPhotoLibrary.shared().performChanges {
					PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
				}
				onResult(true)
			} catch {
				onResult(false)
			}
		}
	}
}
