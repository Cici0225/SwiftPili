import SwiftUI
import UIKit

@MainActor
@propertyWrapper
struct CommentPresentationContext: DynamicProperty {
    @Environment(AppCoordinator.self) private var coordinator
    @AppMotion private var motion

    var wrappedValue: Values {
        Values(coordinator: coordinator, reducesMotion: motion.reducesGeometry, feed: CommentFeedContext())
    }

    @MainActor
    struct Values {
        let coordinator: AppCoordinator
        let reducesMotion: Bool
        let feed: CommentFeedContext

        func bridge<Page: CommentPresentationController>(
            make: @escaping @MainActor () -> Page,
            update: @escaping @MainActor (Page, CommentFeedEnvironment, EnvironmentValues) -> Void
        ) -> CommentPresentationBridge<Page> {
            CommentPresentationBridge(make: make) { page, values in
                update(page, feed.environment(AppServiceEnvironment(comments: values), coordinator: coordinator), values)
            }
        }

        func replies<Page: CommentPresentationController>(
            _ content: CommentReplyContent?, links: ContentLinkLifetime,
            make: @escaping @MainActor () -> Page,
            update: @escaping @MainActor (Page, CommentReplyStack?) -> Void
        ) -> CommentPresentationBridge<Page> {
            bridge(make: make) { page, environment, values in
                let stack = content.map {
                    CommentReplyStack(content: $0, reducesMotion: reducesMotion, environment: environment,
                                      parentLink: values.contentLinkContext, defersLinks: values.contentLinkDefersToParent,
                                      threadLinks: links, presentsThreadUndo: true)
                }
                update(page, stack)
            }
        }
    }
}

@MainActor
protocol CommentPresentationController: UIViewController {
    func teardown()
}

extension CommentDrawerViewController: CommentPresentationController {}
extension PortraitCommentsDrawerViewController: CommentPresentationController {}
extension CommentReplyNavigationController: CommentPresentationController {
    func teardown() { retire() }
}
extension CommentThreadPageController: CommentPresentationController {
    func teardown() { tearDown() }
}

struct CommentPresentationBridge<Page: CommentPresentationController>: UIViewControllerRepresentable {
    let make: @MainActor () -> Page
    let update: @MainActor (Page, EnvironmentValues) -> Void

    func makeUIViewController(context: Context) -> Page { make() }

    func updateUIViewController(_ controller: Page, context: Context) {
        update(controller, context.environment)
    }

    static func dismantleUIViewController(_ controller: Page, coordinator: ()) {
        controller.teardown()
    }
}

struct CommentReplyZoomContainer: View {
    typealias Mount = CommentPresentationMount

    @CommentPresentationContext private var presentation
    @State private var threadLinks = ContentLinkLifetime()
    let content: CommentReplyContent?
    var mount: Mount = .inline

    private var showsAppNotice: Bool {
        if case .drawer = mount { return content != nil }
        return content?.destination != nil
    }

    var body: some View {
        let context = presentation
        Group {
            switch mount {
            case .inline:
                if let content {
                    context.replies(content, links: threadLinks, make: { CommentReplyNavigationController() }) { page, stack in
                        if let stack { page.apply(stack) }
                    }
                }
            case .drawer(let configuration):
                context.replies(content, links: threadLinks, make: { CommentDrawerViewController() }) { page, stack in
                    page.update(configuration, stack: stack)
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .contentLinkFeedback(controller: context.coordinator.contentLinks, scopeID: threadLinks.id)
        .overlay {
            if showsAppNotice {
                Color.clear.allowsHitTesting(false).appNoticeOverlay(bottomPadding: 64)
            }
        }
    }
}
