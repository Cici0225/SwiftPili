import Foundation

enum UserSpaceVideoOrder: String, CaseIterable, Identifiable, Hashable, Sendable {
    case pubdate = "pubdate"
    case click = "click"
    case stow = "stow"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pubdate: String(localized: "Newest")
        case .click: String(localized: "Most Played")
        case .stow: String(localized: "Most Favorited")
        }
    }

    var systemImage: String {
        switch self {
        case .pubdate: "clock"
        case .click: "play.circle"
        case .stow: "star"
        }
    }
}

struct UserSpaceCollection: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case season
        case series

        var badgeLabel: String {
            switch self {
            case .season: String(localized: "Collection")
            case .series: String(localized: "Series")
            }
        }
    }

    let kind: Kind
    let collectionId: Int
    let mid: Int
    let name: String
    let description: String?
    let cover: String?
    let total: Int
    let recentCount: Int

    var id: String { "\(kind.rawValue):\(collectionId)" }
}

struct UserSpaceCollectionArchive: Identifiable, Decodable, Hashable, Sendable {
    let aid: Int
    let bvid: String?
    let title: String
    let pic: String?
    let duration: Int?
    let pubdate: Int?
    let stat: ArchiveStat?

    var id: Int { aid }

    struct ArchiveStat: Decodable, Hashable, Sendable {
        let view: Int?
    }
}

private struct UserSpaceCollectionsEnvelope: Decodable, Sendable {
    let itemsLists: ItemsLists?

    enum CodingKeys: String, CodingKey {
        case itemsLists = "items_lists"
    }

    struct ItemsLists: Decodable, Sendable {
        let seasonsList: [SeasonEntry]?
        let seriesList: [SeriesEntry]?

        enum CodingKeys: String, CodingKey {
            case seasonsList = "seasons_list"
            case seriesList = "series_list"
        }
    }

    struct SeasonEntry: Decodable, Sendable {
        let meta: SeasonMeta?
        let recentAids: [Int]?

        enum CodingKeys: String, CodingKey {
            case meta
            case recentAids = "recent_aids"
        }
    }

    struct SeasonMeta: Decodable, Sendable {
        let seasonId: Int
        let mid: Int?
        let name: String?
        let description: String?
        let cover: String?
        let total: Int?

        enum CodingKeys: String, CodingKey {
            case mid, name, description, cover, total
            case seasonId = "season_id"
        }
    }

    struct SeriesEntry: Decodable, Sendable {
        let meta: SeriesMeta?
        let recentAids: [Int]?
        let archives: [ArchiveCoverStub]?

        enum CodingKeys: String, CodingKey {
            case meta, archives
            case recentAids = "recent_aids"
        }
    }

    struct SeriesMeta: Decodable, Sendable {
        let seriesId: Int
        let mid: Int?
        let name: String?
        let description: String?
        let total: Int?

        enum CodingKeys: String, CodingKey {
            case mid, name, description, total
            case seriesId = "series_id"
        }
    }

    struct ArchiveCoverStub: Decodable, Sendable {
        let pic: String?
    }
}

private struct UserSpaceCollectionArchivesEnvelope: Decodable, Sendable {
    let archives: [UserSpaceCollectionArchive]?
    let page: PageInfo?

    struct PageInfo: Decodable, Sendable {
        let total: Int?
        let num: Int?
        let size: Int?
    }
}

extension UserAPI {
    static func getUserCollections(
        mid: Int,
        pn: Int = 1,
        ps: Int = 20
    ) async throws(BiliError) -> [UserSpaceCollection] {
        let result = try await BiliAPIClient.shared.request(
            BiliEndpoint(
                path: "/x/polymer/web-space/seasons_series_list",
                params: [
                    "mid": String(mid),
                    "page_num": String(pn),
                    "page_size": String(ps),
                ],
                signType: .wbi
            ),
            type: UserSpaceCollectionsEnvelope.self
        )
        return parseCollections(result, fallbackMID: mid)
    }

    static func getCollectionArchives(
        collection: UserSpaceCollection,
        pn: Int = 1,
        ps: Int = 30
    ) async throws(BiliError) -> (items: [UserSpaceCollectionArchive], total: Int) {
        let endpoint: BiliEndpoint
        switch collection.kind {
        case .season:
            endpoint = BiliEndpoint(
                path: "/x/polymer/web-space/seasons_archives_list",
                params: [
                    "mid": String(collection.mid),
                    "season_id": String(collection.collectionId),
                    "sort_reverse": "false",
                    "page_num": String(pn),
                    "page_size": String(ps),
                ],
                signType: .wbi
            )
        case .series:
            endpoint = BiliEndpoint(
                path: "/x/series/archives",
                params: [
                    "mid": String(collection.mid),
                    "series_id": String(collection.collectionId),
                    "only_normal": "true",
                    "sort": "desc",
                    "pn": String(pn),
                    "ps": String(ps),
                ],
                signType: .wbi
            )
        }
        let result = try await BiliAPIClient.shared.request(
            endpoint,
            type: UserSpaceCollectionArchivesEnvelope.self
        )
        let list = result.archives ?? []
        return (list, result.page?.total ?? list.count)
    }

    private static func parseCollections(
        _ envelope: UserSpaceCollectionsEnvelope,
        fallbackMID: Int
    ) -> [UserSpaceCollection] {
        var combined: [UserSpaceCollection] = []
        if let seasons = envelope.itemsLists?.seasonsList {
            for entry in seasons {
                guard let meta = entry.meta else { continue }
                combined.append(UserSpaceCollection(
                    kind: .season,
                    collectionId: meta.seasonId,
                    mid: meta.mid ?? fallbackMID,
                    name: meta.name ?? String(localized: "Collection"),
                    description: meta.description,
                    cover: meta.cover,
                    total: meta.total ?? entry.recentAids?.count ?? 0,
                    recentCount: entry.recentAids?.count ?? 0
                ))
            }
        }
        if let series = envelope.itemsLists?.seriesList {
            for entry in series {
                guard let meta = entry.meta else { continue }
                combined.append(UserSpaceCollection(
                    kind: .series,
                    collectionId: meta.seriesId,
                    mid: meta.mid ?? fallbackMID,
                    name: meta.name ?? String(localized: "Series"),
                    description: meta.description,
                    cover: entry.archives?.first?.pic,
                    total: meta.total ?? entry.recentAids?.count ?? 0,
                    recentCount: entry.recentAids?.count ?? 0
                ))
            }
        }
        return combined
    }
}

