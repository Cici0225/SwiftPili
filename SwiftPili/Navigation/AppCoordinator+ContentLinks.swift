import SwiftUI
import SwiftData
import UIKit

enum NativeRouteDestination {
    case video(VideoRouteTarget, PlayerRoutePosition)
    case bangumi(Int, BangumiHistoryEpisode?, PlayerRoutePosition?)
    case live(Int, PlayerRoutePosition?)
    case offline(OfflinePortraitPagingContext, PlayerRoutePosition)
    case thread(CommentThreadRouteTarget)
    case web(URL)
    case downloads(DownloadsRouteState)
    case messages(parent: ContentLinkContext?)
    case article(Int, ArticleRouteState)
    case userSpace(Int, UserSpaceRouteState)
    case moment(String)
    case chat(Int, String, String?)
    case music(MusicDestination)
    case library(LibraryDestination.Page)
    case search(SearchType, String?)

    @MainActor
    static func stackPage(_ route: Route, parent: ContentLinkContext?, position: PlayerRoutePosition? = nil) -> NativeRouteDestination? {
        switch route {
        case .offlinePlayer(let id, _):
            id.isEmpty ? nil : position.map { .offline(.single(id), $0) }
        case .videoDetail(let target):
            position.map { .video(target, $0) }
        case .liveRoom(let id, _):
            position.map { .live(id, $0) }
        case .bangumiDetail(let id, _):
            position.map { .bangumi(id, nil, $0) }
        case .bangumiHistory(let id, let episode, _):
            position.map { .bangumi(id, episode, $0) }
        case .offlinePager(let context, _):
            context.items[context.initialIndex].downloadID.isEmpty ? nil : position.map { .offline(context, $0) }
        case .chat(let id, let name, let face): .chat(id, name, face)
        case .musicInfo(let destination): .music(destination)
        case .inAppWeb(let url): .web(url)
        case .articleReader(let id): .article(id, ArticleRouteState())
        case .momentDetail(let id): .moment(id)
        case .commentThread(let target): .thread(target)
        default: content(route, parent: parent)
        }
    }

    @MainActor
    static func content(_ route: Route, parent: ContentLinkContext?) -> NativeRouteDestination? {
        switch route {
        case .search(let type, let keyword): .search(type, keyword)
        case .favorites: .library(.favorites)
        case .myBangumi: .library(.myBangumi)
        case .favoriteDetail(let id, let title, let isSeason):
            .library(.detail(id, title, isSeason: isSeason))
        case .history: .library(.history)
        case .following(let mid): .library(.people(.following, mid))
        case .followers(let mid): .library(.people(.followers, mid))
        case .watchLater: .library(.watchLater)
        case .downloads: .downloads(DownloadsRouteState())
        case .messages: .messages(parent: parent)
        case .userSpace(let mid): .userSpace(mid, UserSpaceRouteState(mid: mid))
        case .videoDetail, .liveRoom, .bangumiDetail, .bangumiHistory, .momentDetail, .commentThread,
             .articleReader, .offlinePlayer, .offlinePager, .chat, .musicInfo, .inAppWeb:
            nil
        }
    }
}

typealias NativeRoutePage = NativePage<NativeRouteInput>

@MainActor
struct NativeRouteInput: NativePageInput {
    let destination: NativeRouteDestination
    let coordinator: AppCoordinator
    let environment: AppServiceEnvironment
    let motion: AppMotionPreferences
    let bottomInset: CGFloat
    let scrollTick: Int
    let covers: CoverPresentation
    var nativeDismiss: (@MainActor () -> Void)? = nil
    var liveFlags: LivePresentationFlags? = nil
    var bangumiFlags: BangumiPresentationFlags? = nil

    var host: UIKitHostEnvironment {
        var host = UIKitHostEnvironment(bottomSafeAreaInset: bottomInset)
        switch destination {
        case .chat, .thread: host.keyboardDismissMode = .interactive
        case .search:
            host.scrollToTopTick = scrollTick
            host.keyboardDismissMode = .interactive
        case .userSpace(_, let state): host.onRefresh = { await state.refresh() }
        case .video, .bangumi, .live, .offline, .downloads, .music, .library, .messages, .moment, .article, .web: break
        }
        return host
    }

    func makePage() -> NativeRoutePage {
        switch destination {
        case .video(let target, let position):
            NativeRoutePage(VideoRouteController(target: target, position: position)) { $0.bind($1) }
        case .bangumi(let id, let episode, let position):
            NativeRoutePage(BangumiRouteController(seasonID: id, episode: episode, position: position)) { $0.bind($1) }
        case .live(let id, let position):
            NativeRoutePage(LiveRouteController(roomID: id, position: position)) { $0.bind($1) }
        case .offline(let context, let position):
            NativeRoutePage(OfflinePlayerSessionController(pagingContext: context, routePosition: position,
                coordinator: coordinator, modelContext: environment.modelContext)) { controller, input in
                controller.updateMotion(input.motion, environment: input.environment)
            }
        case .thread(let target): CommentThreadRoutePage.make(self, target: target)
        case .web(let url): WebRoutePage.make(self, url: url)
        case .downloads(let state): DownloadsRoutePage.make(self, state: state)
        case .messages: MessageCenterRoutePage.make(self)
        case .article(let cvid, _): ArticleRoutePage.make(self, cvid: cvid)
        case .userSpace(let mid, _): UserSpaceRoutePage.make(self, mid: mid)
        case .moment(let id): MomentRoutePage.make(self, dynamicID: id)
        case .chat(let id, _, _): ChatRoutePage.make(self, talkerID: id)
        case .search(let type, let keyword): SearchRoutePage.make(self, type: type, keyword: keyword)
        case .music(let value): MusicRoutePage.make(self, destination: value)
        case .library:
            NativeRoutePage(LibraryPageHostController()) { controller, input in
                guard case .library(let page) = input.destination else { return }
                controller.bind(page: page, auth: input.environment.authManager, accounts: input.environment.accountManager,
                                navigation: input.coordinator, bottom: input.bottomInset,
                                dismiss: input.nativeDismiss ?? {})
            }
        }
    }
}

extension AppCoordinator {
    func contentLinkOrigin(_ context: ContentLinkContext? = nil) -> ContentLinkContext? {
        guard let origin = context ?? activeCoverLinkContext ?? rootLinkContext else { return nil }
        let navigation = contentLinkNavigationRevision
        let account = AccountManager.shared.identityRevision
        return origin.guarded { [weak self] in
            self?.contentLinkNavigationRevision == navigation
                && AccountManager.shared.identityRevision == account
        }
    }

    func noteContentLinkNavigationChange() {
        contentLinkNavigationRevision &+= 1
        contentLinks.cancel()
    }

    @discardableResult
    func openContentURL(
        _ url: URL,
        context: ContentLinkContext? = nil,
        beforeNavigate: @escaping @MainActor () -> Void = {}
    ) -> OpenURLAction.Result {
        guard context?.isCurrent() != false else { return .discarded }
        contentLinks.cancel()
        guard BiliURLParser.handlesContent(url) else { return .systemAction }
        guard let captured = contentLinkOrigin(context) else { return .discarded }
        contentLinks.open(url, context: captured) { [weak self] route in
            captured.beforeNavigate()
            beforeNavigate()
            self?.navigate(to: route)
        }
        return .handled
    }
}
