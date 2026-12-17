import Observation
import UIKit

@MainActor
final class DynamicCommentPageController: CommentFeedPageController {
    struct Presentation {
        let total: Int
        let sort: CommentSort?
        let footer: CommentListFooter.State

        @MainActor init(_ session: DynamicCommentSession) {
            total = session.total
            sort = session.source == nil || session.closed ? nil : session.sort
            footer = .init(commentsClosed: session.closed, showsInitialSkeletons: session.showsSkeletons,
                           feedback: session.feedback, isLoading: session.isLoading, isEmpty: session.comments.isEmpty,
                           hasMore: session.hasMore, lineage: session.lineage)
        }
    }

    let state: DynamicCommentPageState
    private var session: DynamicCommentSession { state.session }
    private(set) var actions: DynamicCommentPageState.Actions?
    private var revision: UInt64 = 0
    private let preview = CommentPagePreview()
    var isCurrent: Bool { session.owns(self) }

    convenience init(session: DynamicCommentSession) {
        self.init(state: DynamicCommentPageState(session: session))
    }

    init(state: DynamicCommentPageState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
        session.attach(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var unavailableContent: UIContentUnavailableConfiguration? {
        guard session.source == nil else { return nil }
        var message = UIContentUnavailableConfiguration.empty()
        message.image = UIImage(systemName: "bubble.left.and.exclamationmark.bubble.right")
        message.text = String(localized: "Comments Unavailable")
        message.secondaryText = String(localized: "This post does not expose a comment thread.")
        return message
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isCurrent { session.start() }
    }

    func showPreview(_ item: ImagePreviewItem) {
        if let action = actions?.preview { action(item) }
        else { preview.show(item, from: self) }
    }

    func update(upMid: Int?, animated: Bool, environment: CommentFeedEnvironment, actions: DynamicCommentPageState.Actions) {
        guard isCurrent else { return }
        self.actions = actions
        revision &+= 1
        let current = revision
        let (presentation, items, visible) = withObservationTracking {
            (Presentation(session), state.feedItems(upMid: upMid, page: self), state.canCompose)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.revision == current, let actions = self.actions else { return }
                self.update(upMid: upMid, animated: animated, environment: self.feed.hostEnvironment, actions: actions)
            }
        }
        let composer = state.observeComposer(self, snapshot: environment.snapshot, animated: animated)
        apply(presentation, items: items, composerVisible: visible, environment: environment,
              anchors: state.replies.presentation.anchors, composer: composer) { [weak self] in
            guard let self, self.isCurrent, self.state.replies.target == nil else { return }
            self.actions?.close()
        }
    }

    func apply(_ state: Presentation, items: [UIKitCommentFeedItem], composerVisible: Bool, environment: CommentFeedEnvironment,
               anchors: CommentZoomAnchors, composer: Composer? = nil, onClose: @escaping () -> Void) {
        let lineage = state.footer.lineage
        let active = { [weak self] in
            guard let self else { return false }
            return self.isCurrent && self.state.replies.target == nil && self.session.lineage == lineage
        }
        let header = CommentSheetListHeader(total: state.total, sortSelection: state.sort, anchors: anchors,
                                            onSelectSort: { [session] in
            guard active(), !session.closed, state.sort == session.sort else { return }
            session.refresh(sort: $0)
        }, onClose: onClose)
        let footer = CommentListFooter.make(state.footer) { [session] in
            if active() { session.retry(lineage: lineage) }
        }
        let config = UIKitCommentFeedConfiguration(
            items: items, nativeFooter: footer.makeView, footerFingerprint: footer.fingerprint,
            skeletonCount: state.footer.showsInitialSkeletons ? 6 : 0, showsItemDividers: true, dividerLeadingInset: 48,
            bottomClearance: composerVisible ? 96 : AppSpacing.l, ignoresBottomSafeArea: true,
            keyboardDismissMode: .interactive,
            onRefresh: { [session] in
                if active() { await session.refresh()?.value }
                return false
            },
            onWillDisplayItemAt: { [session] _ in
                guard active(), session.feedback.failure == nil else { return }
                session.loadNext(lineage: lineage)
            }
        )
        super.apply(config: config, environment: environment, header: .sheet(header), locating: false,
                    bottomInset: 0, composer: composer)
    }

    override func tearDown() {
        revision &+= 1
        actions = nil
        state.detach(self)
        preview.dismiss()
        if isCurrent { state.draft.resetSource() }
        session.stop(owner: self)
        super.tearDown()
    }
}
