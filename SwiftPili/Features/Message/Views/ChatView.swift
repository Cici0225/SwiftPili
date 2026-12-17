import Foundation

extension NativeRouteInput {
    @MainActor
    func makePage(after previous: NativeRoutePage?) -> NativeRoutePage {
        guard case let .chat(id, name, face) = destination,
              let center = previous?.controller as? MessageCenterController,
              !center.isPushedChat else { return makePage() }
        let conversation = center.pushedChat(id: id, name: name, face: face)
        return NativeRoutePage(conversation) { controller, input in
            controller.configure(context: input.environment.contentLinkContext,
                                 animateScroll: !input.motion.reducesGeometry,
                                 reduceTransparency: input.environment.effectiveReduceTransparency) { _ in }
        }
    }
}

@MainActor
enum ChatRoutePage {
    static func make(_ input: NativeRouteInput, talkerID: Int) -> NativeRoutePage {
        let controller = ChatPageController(
            model: ChatViewModel(
                talkerId: talkerID,
                authManager: input.environment.authManager,
                accountManager: input.environment.accountManager
            ),
            coordinator: input.coordinator
        )
        return NativeRoutePage(controller) { page, input in
            guard case let .chat(_, name, face) = input.destination else { return }
            page.configure(
                face: face,
                navigationName: name,
                linkContext: input.environment.contentLinkContext,
                animateScroll: !input.motion.reducesGeometry,
                reduceTransparency: input.environment.effectiveReduceTransparency
            )
        }
    }
}
