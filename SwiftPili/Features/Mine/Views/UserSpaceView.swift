import Observation

@MainActor
@Observable
final class UserSpaceRouteState {
    let mid: Int
    private let viewModel: UserSpaceViewModel
    private let relation = UserSpaceRelationModel()
    var showsInlineTitle = false

    init(mid: Int) {
        self.mid = mid
        viewModel = UserSpaceViewModel(initialMid: mid)
    }

    var page: UserSpacePage {
        UserSpacePage(identity: .capture(mid: mid), viewModel: viewModel, relation: relation)
    }

    var title: String {
        guard showsInlineTitle, !viewModel.headerLoadFailed else { return "" }
        return viewModel.userInfo?.name ?? ""
    }

    var handoff: HandoffTarget? {
        guard mid > 0 else { return nil }
        return .userSpace(mid: mid, name: viewModel.userInfo?.name ?? "")
    }

    func refresh() async -> Bool {
        await page.refreshSpace()
    }
}

@MainActor
enum UserSpaceRoutePage {
    static func make(_ input: NativeRouteInput, mid: Int) -> NativeRoutePage {
        NativeRoutePage(UserSpacePageController()) { controller, input in
            guard case let .userSpace(mid, state) = input.destination, state.mid == mid else { return }
            let environment = input.environment
            let comments = CommentFeedContext().environment(environment, coordinator: input.coordinator)
            let parentLink = environment.contentLinkContext
            let defersLinks = environment.contentLinkDefersToParent
            let reducesMotion = input.motion.reducesGeometry
            controller.observeRoute(state) { controller, page, content, ownProfile in
                controller.updatePage(page, content: content, ownProfile: ownProfile, comments: comments,
                                      parentLink: parentLink, defersLinks: defersLinks,
                                      reducesMotion: reducesMotion,
                                      onTitle: { state.showsInlineTitle = $0 })
            }
        }
    }
}
