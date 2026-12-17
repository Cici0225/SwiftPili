@MainActor
enum CommentThreadRoutePage {
    static func make(_ input: NativeRouteInput, target: CommentThreadRouteTarget) -> NativeRoutePage {
        let page = CommentThreadPageController()
        return NativeRoutePage(page) { controller, input in
            guard case .thread(let target) = input.destination else { return }
            let thread = CommentThreadTarget(oid: target.oid, type: target.type, root: target.root,
                                             highlightRpid: target.highlightRpid)
            let environment = CommentFeedContext().environment(input.environment, coordinator: input.coordinator)
            controller.display(.init(target: thread, upMid: target.upMid), environment: environment,
                               animated: !input.motion.reducesGeometry,
                               nativeStack: input.nativeDismiss != nil,
                               parentLink: input.environment.contentLinkContext,
                               noticeCenter: input.environment.appNoticeCenter)
        }
    }
}
