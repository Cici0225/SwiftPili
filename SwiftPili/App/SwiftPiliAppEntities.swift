import AppIntents
import Foundation

enum SwiftPiliIntentError: Error, CustomLocalizedStringResourceConvertible {
	case signInRequired
	case nothingToContinue
	case notFound

	var localizedStringResource: LocalizedStringResource {
		switch self {
		case .signInRequired: "Sign in to SwiftPili first."
		case .nothingToContinue: "There is nothing in your watch history yet."
		case .notFound: "The item could not be found."
		}
	}
}

enum SwiftPiliIntentLinks {
	static func open(_ webURL: URL) {
		var components = URLComponents()
		components.scheme = "swiftpili"
		components.host = "open"
		components.queryItems = [URLQueryItem(name: "url", value: webURL.absoluteString)]
		if let deepLink = components.url {
			Task { @MainActor in AppIntentNavigationBridge.shared.enqueue(deepLink) }
		}
	}
}

// MARK: - Creator

struct UploaderEntity: AppEntity {
	static let typeDisplayRepresentation: TypeDisplayRepresentation = "Creator"
	static let defaultQuery = UploaderQuery()

	let id: Int
	@Property(title: "Name")
	var name: String

	init(id: Int, name: String) {
		self.id = id
		self.name = name
	}

	var displayRepresentation: DisplayRepresentation {
		DisplayRepresentation(title: "\(name)", subtitle: "UID \(id)")
	}

	var spaceURL: URL { URL(string: "https://space.bilibili.com/\(id)")! }
}

struct UploaderQuery: EntityStringQuery {
	func entities(for identifiers: [Int]) async throws -> [UploaderEntity] {
		var result: [UploaderEntity] = []
		for mid in identifiers where mid > 0 {
			if let info = try? await UserAPI.getUserInfo(mid: mid) {
				result.append(UploaderEntity(id: info.mid, name: info.name))
			}
		}
		return result
	}

	func entities(matching string: String) async throws -> [UploaderEntity] {
		guard let mid = AuthManager.shared.dedeUserID.flatMap(Int.init) else { return [] }
		let found = try await UserAPI.searchFollowings(mid: mid, name: string, ps: 20)
		return (found.list ?? []).map { UploaderEntity(id: $0.mid, name: $0.uname) }
	}

	func suggestedEntities() async throws -> [UploaderEntity] {
		guard let mid = AuthManager.shared.dedeUserID.flatMap(Int.init) else { return [] }
		let page = try await UserAPI.getFollowing(mid: mid, pn: 1, ps: 30)
		return (page.list ?? []).map { UploaderEntity(id: $0.mid, name: $0.uname) }
	}
}

// MARK: - Video

struct VideoEntity: AppEntity {
	static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bilibili Video"
	static let defaultQuery = VideoQuery()

	let id: String
	@Property(title: "Title")
	var title: String
	@Property(title: "Creator")
	var creator: String
	@Property(title: "Link")
	var url: URL

	init(bvid: String, title: String, creator: String) {
		id = bvid
		self.title = title
		self.creator = creator
		url = URL(string: "https://www.bilibili.com/video/\(bvid)") ?? URL(string: "https://www.bilibili.com")!
	}

	var displayRepresentation: DisplayRepresentation {
		DisplayRepresentation(title: "\(title)", subtitle: "\(creator)")
	}
}

struct VideoQuery: EntityQuery {
	func entities(for identifiers: [String]) async throws -> [VideoEntity] {
		var result: [VideoEntity] = []
		for bvid in identifiers {
			if let info = try? await VideoAPI.getVideoInfo(id: .bvid(bvid)) {
				result.append(VideoEntity(bvid: info.bvid, title: info.title, creator: info.owner.name))
			}
		}
		return result
	}

	func suggestedEntities() async throws -> [VideoEntity] {
		guard AuthManager.shared.isLoggedIn else { return [] }
		let history = try await UserAPI.getHistory(ps: 10, kind: .video)
		return (history.list ?? []).compactMap { item in
			item.bvid.map { VideoEntity(bvid: $0, title: item.title, creator: item.authorName) }
		}
	}
}

// MARK: - Actions

struct OpenUploaderIntent: AppIntent {
	static let title: LocalizedStringResource = "Open Creator in SwiftPili"
	static let description = IntentDescription("Opens a creator's space in SwiftPili.")
	static let openAppWhenRun = true

	@Parameter(title: "Creator")
	var uploader: UploaderEntity

	static var parameterSummary: some ParameterSummary {
		Summary("Open \(\.$uploader) in SwiftPili")
	}

	func perform() async throws -> some IntentResult {
		SwiftPiliIntentLinks.open(uploader.spaceURL)
		return .result()
	}
}

struct GetLatestVideosIntent: AppIntent {
	static let title: LocalizedStringResource = "Get Latest Videos from Creator"
	static let description = IntentDescription("Returns a creator's most recent uploads for use in other shortcuts.")

	@Parameter(title: "Creator")
	var uploader: UploaderEntity

	@Parameter(title: "Count", default: 5, inclusiveRange: (1, 30))
	var count: Int

	static var parameterSummary: some ParameterSummary {
		Summary("Get the latest \(\.$count) videos from \(\.$uploader)")
	}

	func perform() async throws -> some IntentResult & ReturnsValue<[VideoEntity]> {
		let result = try await MessageAPI.getUserVideos(mid: uploader.id, pn: 1, ps: count)
		let videos = (result.list?.vlist ?? []).compactMap { item in
			item.bvid.map { VideoEntity(bvid: $0, title: item.title, creator: uploader.name) }
		}
		return .result(value: videos)
	}
}

struct OpenVideoIntent: AppIntent {
	static let title: LocalizedStringResource = "Play Video in SwiftPili"
	static let description = IntentDescription("Opens and plays a Bilibili video in SwiftPili.")
	static let openAppWhenRun = true

	@Parameter(title: "Video")
	var video: VideoEntity

	static var parameterSummary: some ParameterSummary {
		Summary("Play \(\.$video) in SwiftPili")
	}

	func perform() async throws -> some IntentResult {
		SwiftPiliIntentLinks.open(video.url)
		return .result()
	}
}

struct ContinueWatchingIntent: AppIntent {
	static let title: LocalizedStringResource = "Continue Watching"
	static let description = IntentDescription("Resumes the most recent item in your watch history.")
	static let openAppWhenRun = true

	func perform() async throws -> some IntentResult {
		guard AuthManager.shared.isLoggedIn else { throw SwiftPiliIntentError.signInRequired }
		let history = try await UserAPI.getHistory(ps: 5)
		guard let latest = history.list?.first, let url = HistoryItemRouting.shareURL(for: latest) else {
			throw SwiftPiliIntentError.nothingToContinue
		}
		SwiftPiliIntentLinks.open(url)
		return .result()
	}
}

struct AddToWatchLaterIntent: AppIntent {
	static let title: LocalizedStringResource = "Add to Watch Later"
	static let description = IntentDescription("Adds a video to your Bilibili Watch Later list.")

	@Parameter(title: "Video")
	var video: VideoEntity

	static var parameterSummary: some ParameterSummary {
		Summary("Add \(\.$video) to Watch Later")
	}

	func perform() async throws -> some IntentResult & ProvidesDialog {
		guard AuthManager.shared.isLoggedIn else { throw SwiftPiliIntentError.signInRequired }
		guard let info = try? await VideoAPI.getVideoInfo(id: .bvid(video.id)) else {
			throw SwiftPiliIntentError.notFound
		}
		_ = try await UserAPI.addToWatchLater(aid: info.aid)
		return .result(dialog: "Added to Watch Later.")
	}
}
