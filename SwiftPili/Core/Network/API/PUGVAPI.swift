import Foundation

/// Bilibili courses (课堂 / cheese).
struct PUGVSeason: Decodable, Sendable {
	let seasonId: Int
	let title: String
	let subtitle: String?
	let cover: String?
	let upInfo: UpInfo?
	let episodes: [Episode]

	struct UpInfo: Decodable, Sendable {
		let mid: Int?
		let uname: String?
		let avatar: String?
	}

	struct Episode: Decodable, Sendable, Equatable {
		let id: Int
		let aid: Int
		let cid: Int
		let title: String
		let cover: String?
		let duration: Int
		let releaseDate: Int?
		let play: Int?
		let canView: Bool

		enum CodingKeys: String, CodingKey {
			case id, aid, cid, title, cover, duration, play
			case releaseDate = "release_date"
			case canView = "episode_can_view"
		}

		init(id: Int, aid: Int, cid: Int, title: String, cover: String? = nil, duration: Int = 0,
			 releaseDate: Int? = nil, play: Int? = nil, canView: Bool) {
			self.id = id
			self.aid = aid
			self.cid = cid
			self.title = title
			self.cover = cover
			self.duration = duration
			self.releaseDate = releaseDate
			self.play = play
			self.canView = canView
		}

		init(from decoder: any Decoder) throws {
			let container = try decoder.container(keyedBy: CodingKeys.self)
			id = (try? container.decode(Int.self, forKey: .id)) ?? 0
			aid = (try? container.decode(Int.self, forKey: .aid)) ?? 0
			cid = (try? container.decode(Int.self, forKey: .cid)) ?? 0
			title = (try? container.decode(String.self, forKey: .title)) ?? ""
			cover = try? container.decodeIfPresent(String.self, forKey: .cover)
			duration = (try? container.decode(Int.self, forKey: .duration)) ?? 0
			releaseDate = try? container.decodeIfPresent(Int.self, forKey: .releaseDate)
			play = try? container.decodeIfPresent(Int.self, forKey: .play)
			canView = (try? container.decode(Bool.self, forKey: .canView)) ?? false
		}
	}

	enum CodingKeys: String, CodingKey {
		case title, subtitle, cover, episodes
		case seasonId = "season_id"
		case upInfo = "up_info"
	}

	init(seasonId: Int, title: String, subtitle: String? = nil, cover: String? = nil, upInfo: UpInfo? = nil,
		 episodes: [Episode]) {
		self.seasonId = seasonId
		self.title = title
		self.subtitle = subtitle
		self.cover = cover
		self.upInfo = upInfo
		self.episodes = episodes
	}

	init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		seasonId = try container.decode(Int.self, forKey: .seasonId)
		title = (try? container.decode(String.self, forKey: .title)) ?? ""
		subtitle = try? container.decodeIfPresent(String.self, forKey: .subtitle)
		cover = try? container.decodeIfPresent(String.self, forKey: .cover)
		upInfo = try? container.decodeIfPresent(UpInfo.self, forKey: .upInfo)
		episodes = (try? container.decode([Episode].self, forKey: .episodes)) ?? []
	}

	/// Episodes the current account can actually play (free previews or purchased).
	var playableEpisodes: [Episode] { episodes.filter { $0.canView && $0.aid > 0 && $0.cid > 0 } }
}

enum PUGVAPI {
	static func season(seasonId: Int? = nil, episodeId: Int? = nil) async throws(BiliError) -> PUGVSeason {
		var params: [String: String] = [:]
		if let seasonId { params["season_id"] = String(seasonId) }
		if let episodeId { params["ep_id"] = String(episodeId) }
		return try await BiliAPIClient.shared.request(
			BiliEndpoint(path: "/pugv/view/web/season", params: params, signType: .none),
			type: PUGVSeason.self
		)
	}

	static func getPlayURL(aid: Int, cid: Int, epId: Int, quality: Int, fnval: Int) async throws(BiliError) -> PlayURLResult {
		try await BiliAPIClient.shared.request(
			BiliEndpoint(
				path: "/pugv/player/web/playurl",
				params: [
					"avid": String(aid), "cid": String(cid), "ep_id": String(epId),
					"qn": String(quality), "fnval": String(fnval), "fnver": "0", "fourk": "1",
					"voice_balance": "0", "gaia_source": "pre-load",
					"isGaiaAvoided": "true", "web_location": "1315873",
				],
				signType: .none
			),
			type: PlayURLResult.self
		)
	}
}
