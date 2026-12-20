import Foundation
import Testing
@testable import SwiftPili

@MainActor
struct OfflineArtworkTests {
	private func fixture() throws -> DownloadedVideo {
		let video = DownloadedVideo(
			aid: 12, bvid: "BV1Offline", cid: 13, title: "Local", coverURL: "https://example.com/remote.jpg",
			ownerName: "Artist", durationSeconds: 60, qualityCode: 80, qualityLabel: "1080P",
			codecs: "", folderName: "offline-artwork-" + UUID().uuidString,
			hasSeparateAudio: false, fileSizeBytes: 1, ownerMid: 89,
			ownerAvatarURL: "https://example.com/remote-face.jpg"
		)
		try FileManager.default.createDirectory(at: video.folderURL, withIntermediateDirectories: true)
		return video
	}

	@Test func absentAndBackfilledFilesNeverUseRemoteResources() throws {
		let video = try fixture()
		defer {
			OfflineDetailSnapshot.invalidate(video.folderURL)
			try? FileManager.default.removeItem(at: video.folderURL)
		}
		func rows(_ mode: DownloadBrowseMode) -> [DownloadsCompletedRow] {
			DownloadsCompletedList(completed: [video], mode: mode, sort: .recentlyAdded, broken: [],
								   selection: nil, exporting: false, uploaders: [], series: [],
								   searching: false, hasActive: false, hasExports: false).rows
		}
		func queue() -> PlaybackQueueContext? {
			OfflinePlaybackQueuePolicy.makeQueueContext(pagingContext: .single(video.id),
														validVideos: [video], selectedDownloadID: video.id)
		}
		#expect(rows(.all).first?.cover == "")
		#expect(rows(.byUploader).first?.avatar == nil)
		#expect(queue()?.currentItem?.coverURL == nil)
		#expect(OfflineDetailSnapshot.load(for: video) == nil)

		let cover = video.folderURL.appendingPathComponent(OfflineDetailSnapshot.coverName)
		let avatar = video.folderURL.appendingPathComponent(OfflineDetailSnapshot.avatarName)
		try Data([1]).write(to: cover)
		try Data([2]).write(to: avatar)
		let snapshot = OfflineDetailSnapshot(
			desc: "Stored", tags: ["One"], pubdate: 123, view: 100, danmaku: 20,
			episodes: [.init(aid: 12, bvid: "BV1Offline", cid: 14, indexLabel: "P2",
							 title: "Two", durationSeconds: 60, coverURL: "", ownerName: "Artist")]
		)
		try snapshot.save(in: video.folderURL)
		OfflineDetailSnapshot.invalidate(video.folderURL)
		#expect(OfflineDetailSnapshot.load(for: video) == snapshot)
		#expect(rows(.all).first?.cover == cover.absoluteString)
		#expect(rows(.byUploader).first?.avatar == avatar.absoluteString)
		#expect(queue()?.currentItem?.coverURL == cover.absoluteString)
		let request = UIKitCoverPipeline.request(urlString: cover.absoluteString,
												 drawnBox: CGSize(width: 88, height: 50), scale: 2)
		#expect(request.url == cover)
		let face = UIKitCoverPipeline.avatarRequest(urlString: avatar.absoluteString, pointSize: 38, scale: 2)
		#expect(face.url == avatar)
	}

	@Test func sharedAvatarSurvivesDeletionOfOneDownload() async throws {
		let first = try fixture()
		defer { try? FileManager.default.removeItem(at: first.folderURL) }
		let second = try fixture()
		defer { try? FileManager.default.removeItem(at: second.folderURL) }
		let avatars = OfflineAvatarLinks()
		let image = Data([10, 11, 12])
		#expect(await avatars.store(image, mid: first.ownerMid, in: first.folderURL))
		#expect(await avatars.store(image, mid: second.ownerMid, in: second.folderURL))
		let one = try #require(OfflineDetailSnapshot.avatarURL(in: first.folderURL))
		let two = try #require(OfflineDetailSnapshot.avatarURL(in: second.folderURL))
		let files = FileManager.default
		let firstID = try files.attributesOfItem(atPath: one.path)[.systemFileNumber] as? NSNumber
		let secondID = try files.attributesOfItem(atPath: two.path)[.systemFileNumber] as? NSNumber
		#expect(firstID != nil && firstID == secondID)
		try files.removeItem(at: first.folderURL)
		#expect(try Data(contentsOf: two) == image)
		try files.removeItem(at: second.folderURL)
		#expect(!files.fileExists(atPath: one.path) && !files.fileExists(atPath: two.path))
	}
}
