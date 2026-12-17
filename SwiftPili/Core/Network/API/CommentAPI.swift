import Foundation
import os

enum CommentAPI {
    private struct WbiFallbackKey: Hashable, Sendable {
        let oid: Int
        let type: Int
        let sort: Int
    }

    private struct WbiFallbackState: Sendable {
        let nextPage: Int
        let nextOffset: String?
        let isEnd: Bool
        let totalCount: Int?
    }

    private static let wbiFallbackCache = OSAllocatedUnfairLock<[WbiFallbackKey: WbiFallbackState]>(initialState: [:])

    private static func encodePaginationStr(offset: String?) -> String? {
        guard let offset, !offset.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ["offset": offset]),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return json
    }
    enum ListAuthentication: Sendable {
        case shared
        case anonymous
        case account(UserAPI.RelationMutationAuthentication)

        var headers: [String: String] {
            if case .account(let authentication) = self { return authentication.headers }
            return [:]
        }

        var cookiePolicy: BiliAPIClient.CookiePolicy {
            if case .shared = self { return .shared }
            return .isolated
        }
    }

    static func getComments(
        oid: Int,
        type: Int = 1,
        sort: Int = 0,
        pn: Int = 1,
        ps: Int = 20,
        authentication: ListAuthentication = .shared
    ) async throws(BiliError) -> CommentResult {
        let fallbackKey = WbiFallbackKey(oid: oid, type: type, sort: sort)
        if pn >= 2, let state = wbiFallbackCache.withLock({ $0[fallbackKey] }), state.nextPage == pn {
            if state.isEnd || state.nextOffset == nil || state.nextOffset?.isEmpty == true {
                return CommentResult(
                    replies: [],
                    page: state.totalCount.map { CommentResult.CommentPage(count: $0, num: pn, size: ps) },
                    cursorNextOffset: nil,
                    cursorIsEnd: true
                )
            }
            return try await fetchWbiMainComments(
                oid: oid, type: type, sort: sort, pn: pn, ps: ps,
                offset: state.nextOffset, authentication: authentication, fallbackKey: fallbackKey
            )
        }

        do {
            let result = try await BiliAPIClient.shared.request(
                BiliEndpoint(
                    path: "/x/v2/reply",
                    params: [
                        "oid": String(oid),
                        "type": String(type),
                        "sort": String(sort),
                        "pn": String(pn),
                        "ps": String(ps),
                    ],
                    headers: authentication.headers
                ),
                type: CommentResult.self,
                cookiePolicy: authentication.cookiePolicy
            )
            if pn == 1 {
                wbiFallbackCache.withLock { _ = $0.removeValue(forKey: fallbackKey) }
            }
            return result
        } catch {
            guard pn == 1, !error.isCancellation, !Task.isCancelled else { throw error }
            if case .apiError(let code, _) = error, code == 12002 || code == 12061 {
                throw error
            }
            PlayerLog.log("[CommentAPI] /x/v2/reply failed (\(error)), falling back to /x/v2/reply/wbi/main")
            return try await fetchWbiMainComments(
                oid: oid, type: type, sort: sort, pn: 1, ps: ps,
                offset: nil, authentication: authentication, fallbackKey: fallbackKey
            )
        }
    }

    private static func fetchWbiMainComments(
        oid: Int,
        type: Int,
        sort: Int,
        pn: Int,
        ps: Int,
        offset: String?,
        authentication: ListAuthentication,
        fallbackKey: WbiFallbackKey
    ) async throws(BiliError) -> CommentResult {
        var params: [String: String] = [
            "oid": String(oid),
            "type": String(type),
            "mode": sort == 0 ? "2" : "3",
            "ps": String(ps),
        ]
        if let paginationStr = encodePaginationStr(offset: offset) {
            params["pagination_str"] = paginationStr
        }
        let result = try await BiliAPIClient.shared.request(
            BiliEndpoint(
                path: "/x/v2/reply/wbi/main",
                params: params,
                headers: authentication.headers
            ),
            type: CommentResult.self,
            cookiePolicy: authentication.cookiePolicy
        )
        let nextState = WbiFallbackState(
            nextPage: pn + 1,
            nextOffset: result.cursorNextOffset,
            isEnd: result.cursorIsEnd ?? ((result.replies ?? []).isEmpty),
            totalCount: result.page?.count
        )
        wbiFallbackCache.withLock { cache in
            if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
            cache[fallbackKey] = nextState
        }
        return result
    }

    static func getReplies(
        oid: Int,
        rootID: Int,
        type: Int = 1,
        pn: Int = 1,
        ps: Int = 20
    ) async throws(BiliError) -> CommentResult {
        try await BiliAPIClient.shared.request(
            BiliEndpoint(
                path: "/x/v2/reply/reply",
                params: [
                    "oid": String(oid),
                    "type": String(type),
                    "root": String(rootID),
                    "pn": String(pn),
                    "ps": String(ps),
                ],

            ),
            type: CommentResult.self
        )
    }

    static func postComment(
        oid: Int,
        message: String,
        type: Int = 1,
        root: Int? = nil,
        parent: Int? = nil,
        pictures: [ComposedPicture] = [],
        authentication: UserAPI.RelationMutationAuthentication? = nil
    ) async throws(BiliError) -> PostCommentResult {
        var params: [String: String] = [
            "oid": String(oid),
            "type": String(type),
            "message": message,
        ]
        if authentication == nil {
            guard let csrf = AuthManager.shared.biliJct else { throw .authRequired }
            params["csrf"] = csrf
        }
        if let root { params["root"] = String(root) }
        if let parent { params["parent"] = String(parent) }
        if !pictures.isEmpty {
            guard let data = try? JSONSerialization.data(withJSONObject: pictures.map(\.asJSONObject)),
                  let json = String(data: data, encoding: .utf8) else {
                throw .apiError(code: -1, message: "Failed to encode comment pictures")
            }
            params["pictures"] = json
        }

        let path = "/x/v2/reply/add"
        if let authentication {
            return try await BiliAPIClient.shared.request(
                authentication.post(path: path, params: params),
                type: PostCommentResult.self,
                cookiePolicy: .isolated
            )
        }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(path: path, method: .post, params: params),
            type: PostCommentResult.self
        )
    }

    /// Like / unlike a comment (/x/v2/reply/action).
    static func likeComment(
        oid: Int,
        type: Int,
        rpid: Int,
        like: Bool
    ) async throws(BiliError) -> EmptyResult {
        guard let csrf = AuthManager.shared.biliJct else { throw .authRequired }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(
                path: "/x/v2/reply/action",
                method: .post,
                params: [
                    "oid": String(oid), "type": String(type),
                    "rpid": String(rpid), "action": like ? "1" : "0",
                    "csrf": csrf,
                ]
            ),
            type: EmptyResult.self
        )
    }

    static func hateComment(
        oid: Int,
        type: Int,
        rpid: Int,
        hate: Bool
    ) async throws(BiliError) -> EmptyResult {
        guard let csrf = AuthManager.shared.biliJct else { throw .authRequired }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(
                path: "/x/v2/reply/hate",
                method: .post,
                params: [
                    "oid": String(oid), "type": String(type),
                    "rpid": String(rpid), "action": hate ? "1" : "0",
                    "csrf": csrf,
                ]
            ),
            type: EmptyResult.self
        )
    }

    static let reportReasons: [(code: Int, label: String)] = [
        (1, String(localized: "Spam")),
        (2, String(localized: "Pornography")),
        (3, String(localized: "Flooding")),
        (4, String(localized: "Provocation")),
        (5, String(localized: "Spoiler")),
        (7, String(localized: "Personal attack")),
        (8, String(localized: "Irrelevant")),
        (0, String(localized: "Other")),
    ]

    static func deleteComment(
        oid: Int,
        type: Int,
        rpid: Int
    ) async throws(BiliError) -> EmptyResult {
        guard let csrf = AuthManager.shared.biliJct else { throw .authRequired }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(path: "/x/v2/reply/del", method: .post, params: [
                "oid": String(oid), "type": String(type),
                "rpid": String(rpid), "csrf": csrf,
            ]),
            type: EmptyResult.self
        )
    }

    static func reportComment(
        oid: Int,
        type: Int,
        rpid: Int,
        reason: Int,
        content: String = ""
    ) async throws(BiliError) -> EmptyResult {
        guard let csrf = AuthManager.shared.biliJct else { throw .authRequired }
        var params: [String: String] = [
            "oid": String(oid), "type": String(type),
            "rpid": String(rpid), "reason": String(reason),
            "csrf": csrf,
            // Bilibili's /x/v2/reply/report endpoint expects these client metadata fields.
            "gaia_source": "main_h5",
            "scene": "main",
            "platform": "android",
            "add_blacklist": "0",
        ]
        if !content.isEmpty { params["content"] = content }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(path: "/x/v2/reply/report", method: .post, params: params),
            type: EmptyResult.self
        )
    }

    static func getEmotePanel() async throws(BiliError) -> EmotePanelResult {
        let panel = try await BiliAPIClient.shared.request(
            BiliEndpoint(path: "/x/emote/user/panel/web", params: ["business": "reply"]),
            type: EmotePanelResult.self
        )
        if panel.packages?.contains(where: { $0.emote?.isEmpty == false }) == true {
            return panel
        }
        return try await BiliAPIClient.shared.request(
            BiliEndpoint(path: "/x/emote/package", params: ["business": "reply", "ids": "1"]),
            type: EmotePanelResult.self
        )
    }

    enum CommentVisibility {
        case visible
        case hidden
        case unknown
    }

    static func checkCommentVisibleAnonymously(
        oid: Int,
        rpid: Int,
        root: Int? = nil,
        type: Int = 1,
        access: ExperimentalAccessReceipt,
        operation: ExperimentalAccessPermit? = nil
    ) async -> CommentVisibility {
        let permission = VerificationPermission(access: access, operation: operation)
        guard permission.isValid else { return .unknown }
        let ps = 49
        if let root {
            guard let first = await fetchListAnonymously(
                oid: oid, type: type, root: root, pn: 1, ps: ps, offset: nil, permission: permission
            ) else {
                return .unknown
            }
            if contains(first, rpid: rpid) { return .visible }
            let firstReplies = first.replies ?? []
            let total = first.page?.count ?? firstReplies.count
            // Use the server's effective page size (may be clamped below 49) to avoid landing on the wrong page.
            let effectivePageSize = max(1, first.page?.size ?? (firstReplies.isEmpty ? ps : firstReplies.count))
            if total > effectivePageSize {
                let lastPage = max(2, (total + effectivePageSize - 1) / effectivePageSize)
                guard let last = await fetchListAnonymously(
                    oid: oid, type: type, root: root, pn: lastPage, ps: effectivePageSize, offset: nil, permission: permission
                ) else {
                    return .unknown
                }
                if contains(last, rpid: rpid) { return .visible }

                var earliestCheckedTailRpid = (last.replies ?? []).map(\.rpid).min()
                if lastPage > 2 {
                    guard let prev = await fetchListAnonymously(
                        oid: oid, type: type, root: root, pn: lastPage - 1, ps: effectivePageSize, offset: nil, permission: permission
                    ) else {
                        return .unknown
                    }
                    if contains(prev, rpid: rpid) { return .visible }
                    if let prevMin = (prev.replies ?? []).map(\.rpid).min() {
                        earliestCheckedTailRpid = earliestCheckedTailRpid.map { min($0, prevMin) } ?? prevMin
                    }
                }

                // If unscanned middle pages exist and target sits chronologically between page 1 and the checked tail,
                // report inconclusive (.unknown) instead of a false shadow-ban warning.
                let page1Max = firstReplies.map(\.rpid).max() ?? 0
                if lastPage > 3, let tailMin = earliestCheckedTailRpid, rpid > page1Max, rpid < tailMin {
                    return .unknown
                }
            }
            return .hidden
        }

        // Top-level comments: scan up to 3 latest-first pages (mode=2) using cursor pagination.
        var nextOffset: String?
        let maxPages = 3
        for pageIndex in 0 ..< maxPages {
            guard let page = await fetchListAnonymously(
                oid: oid, type: type, root: nil, pn: pageIndex + 1, ps: 30, offset: nextOffset, permission: permission
            ) else {
                return .unknown
            }
            if contains(page, rpid: rpid) { return .visible }
            let pageReplies = page.replies ?? []
            if pageReplies.isEmpty || page.cursorIsEnd == true {
                return .hidden
            }
            // In latest-first (mode=2) ordering, seeing any regular reply older than target rpid
            // confirms we already scanned past its chronological slot.
            if pageReplies.contains(where: { $0.rpid < rpid }) {
                return .hidden
            }
            guard let offset = page.cursorNextOffset, !offset.isEmpty else {
                return .unknown
            }
            nextOffset = offset
        }
        // Reached the scan limit without passing target's chronological position (e.g. older comment or busy thread).
        return .unknown
    }

    private struct VerificationPermission: Sendable {
        let access: ExperimentalAccessReceipt
        let operation: ExperimentalAccessPermit?
        var isValid: Bool {
            !Task.isCancelled && access.feature == .commentTools && access.isValid
                && operation?.isValid != false && ExperimentalSettingsPolicy.isAllowed(.commentTools)
        }
    }

    private static func contains(_ result: CommentResult, rpid: Int) -> Bool {
        let items = (result.topReplies ?? []) + (result.replies ?? [])
        return items.contains { $0.rpid == rpid }
            || items.contains { ($0.replies ?? []).contains { $0.rpid == rpid } }
    }

    private static func fetchListAnonymously(
        oid: Int,
        type: Int,
        root: Int?,
        pn: Int,
        ps: Int,
        offset: String?,
        permission: VerificationPermission
    ) async -> CommentResult? {
        guard permission.isValid else { return nil }
        var comps: URLComponents
        if let root {
            comps = URLComponents(string: "https://api.bilibili.com/x/v2/reply/reply")!
            comps.queryItems = [
                URLQueryItem(name: "oid", value: String(oid)),
                URLQueryItem(name: "type", value: String(type)),
                URLQueryItem(name: "pn", value: String(pn)),
                URLQueryItem(name: "ps", value: String(ps)),
                URLQueryItem(name: "root", value: String(root)),
            ]
        } else {
            var rawParams: [String: String] = [
                "oid": String(oid),
                "type": String(type),
                "mode": "2",
                "ps": String(ps),
            ]
            if let paginationStr = encodePaginationStr(offset: offset) {
                rawParams["pagination_str"] = paginationStr
            }
            guard let signed = try? await WBISigner.shared.sign(params: rawParams) else { return nil }
            guard permission.isValid else { return nil }
            comps = URLComponents(string: "https://api.bilibili.com/x/v2/reply/wbi/main")!
            comps.queryItems = signed
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard permission.isValid, let url = comps.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue(BiliAPIClient.defaultReferer, forHTTPHeaderField: "Referer")
        request.setValue(BiliAPIClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            guard permission.isValid else { return nil }
            let (data, response) = try await session.data(for: request)
            guard permission.isValid, let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            struct Wrapper: Decodable {
                let code: Int
                let data: CommentResult?
            }
            let wrapper = try JSONDecoder().decode(Wrapper.self, from: data)
            return wrapper.code == 0 ? wrapper.data : nil
        } catch {
            guard permission.isValid else { return nil }
            PlayerLog.log("[CommentAPI] anonymous visibility fetch failed: \(error)")
            return nil
        }
    }
}
