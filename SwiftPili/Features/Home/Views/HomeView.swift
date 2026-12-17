import Foundation

enum HomeSection: String, CaseIterable {
    case recommend = "Recommend"
    case popular = "Popular"
    case ranking = "Ranking"
    case anime = "Anime"
    case movies = "Movies"

    var title: String {
        switch self {
        case .recommend: String(localized: "Recommend")
        case .popular: String(localized: "Popular")
        case .ranking: String(localized: "Ranking")
        case .anime: String(localized: "Anime")
        case .movies: String(localized: "Movies")
        }
    }

    var icon: String {
        switch self {
        case .recommend: "sparkles"
        case .popular: "flame"
        case .ranking: "chart.bar"
        case .anime: "play.square.stack"
        case .movies: "film"
        }
    }
}

@MainActor
enum HomeRootPage {
    static func make(_ input: ShellRootInput) -> ShellRootPage {
        ShellRootPage(HomePageController(coordinator: input.coordinator)) { controller, _ in
            controller.syncNavigationItem()
        }
    }
}
