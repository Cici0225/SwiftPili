import Foundation

enum DynamicsPrimaryTab: String, Hashable, Sendable {
    case all
    case article

    init(selection: DynamicFeedSelection) {
        switch selection {
        case .category(.article): self = .article
        case .category(.all), .category(.bangumi), .people: self = .all
        }
    }
}

@MainActor
enum DynamicsRootPage {
    static func make(_ input: ShellRootInput) -> ShellRootPage {
        ShellRootPage(DynamicsPageController()) { page, input in
            let environment = input.environment
            page.updatePage(
                account: DynamicsPageAccount.capture(),
                coordinator: input.coordinator,
                environment: CommentFeedContext().environment(environment, coordinator: input.coordinator),
                parentLink: environment.contentLinkContext,
                defersLinks: environment.contentLinkDefersToParent,
                reducesMotion: input.motion.reducesGeometry
            )
        }
    }
}
