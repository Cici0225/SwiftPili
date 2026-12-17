import UIKit

@MainActor
enum CommentPresentationMount {
    case inline
    case drawer(CommentDrawerConfiguration)
}

@MainActor
struct CommentDrawerConfiguration {
    let presentation: CommentZoomPresentation
    let isPresented: Bool
    let allowsInteractiveDismissal: Bool
    let reducesMotion: Bool
    let interfaceStyle: UIUserInterfaceStyle
    let onPresentationChanged: (Bool) -> Void
    let onDismissed: () -> Void
}

@MainActor
struct PortraitCommentsDrawerConfiguration {
    let isPresented: Bool
    let contentKey: Int
    let interfaceStyle: UIUserInterfaceStyle
    let reducesMotion: Bool
    let drawerController: PortraitCommentsDrawerController
    let allowsInteractiveDismissal: Bool
    let onRequestBindingDismiss: @MainActor () -> Void
    let onDismissed: @MainActor () -> Void
}

@MainActor
struct CommentReplyContent {
    let presentation: CommentZoomPresentation
    let root: CommentReplyRoot
    let destination: CommentReplyDestination?
    var ownsKeyboardSafeArea = true
    var allowsEmbeddedInteractivePop = false
    let onDismissed: () -> Void
}

struct CommentReplyZoomConfiguration {
    let reducesMotion: Bool
    let ownsKeyboardSafeArea: Bool
    let allowsEmbeddedInteractivePop: Bool
    let onDismissed: () -> Void
    var presentsThreadUndo = false
}

@MainActor
struct CommentReplyStack {
    let content: CommentReplyContent
    let reducesMotion: Bool
    let environment: CommentFeedEnvironment
    let parentLink: ContentLinkContext?
    let defersLinks: Bool
    let threadLinks: ContentLinkLifetime
    // Native presenters such as Dynamics already supply their own undo control.
    var presentsThreadUndo = false

    var configuration: CommentReplyZoomConfiguration {
        .init(reducesMotion: reducesMotion, ownsKeyboardSafeArea: content.ownsKeyboardSafeArea,
              allowsEmbeddedInteractivePop: content.allowsEmbeddedInteractivePop, onDismissed: content.onDismissed,
              presentsThreadUndo: presentsThreadUndo)
    }
}

extension CommentThreadContent {
    static func usesBezelInsets(standalone: Bool, regularWidth: Bool, window: @autoclosure () -> UIWindow?) -> Bool {
        guard !standalone, !regularWidth else { return false }
        return !DeviceCapability.supportsPadFormSheetPresentation
            || window()?.traitCollection.horizontalSizeClass != .regular
    }
}
