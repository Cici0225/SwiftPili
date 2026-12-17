import Foundation

@MainActor
enum MessageCenterRoutePage {
    static func make(_ input: NativeRouteInput) -> NativeRoutePage {
        let auth = input.environment.authManager
        let accounts = input.environment.accountManager
        let center = MessageCenterController(coordinator: input.coordinator, accountSource: {
            .current(authManager: auth, accountManager: accounts)
        }) { id in
            ChatViewModel(talkerId: id, authManager: auth, accountManager: accounts)
        }
        return NativeRoutePage(center) { controller, input in
            guard case .messages(let parent) = input.destination else { return }
            let navigation = controller.notificationNavigation
            navigation.update(input.host, parent: parent, reducesMotion: input.motion.reducesGeometry)
            controller.configure(context: input.environment.contentLinkContext,
                                 ownsScope: input.nativeDismiss != nil,
                                 animateScroll: !input.motion.reducesGeometry,
                                 reduceTransparency: input.environment.effectiveReduceTransparency) {
                [weak controller, weak navigation, app = input.coordinator] route in
                guard let controller else { return }
                navigation?.open(route, from: controller, coordinator: app)
            }
        }
    }
}
