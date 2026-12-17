import Foundation

@MainActor
struct VideoDetailCommentComposerBar {
    let composer: VideoCommentComposerState
    let model: VideoDetailViewModel
    let requestedVideoID: VideoID
    let bezelAware: Bool
    let isEditorVisible: @MainActor () -> Bool
    let isModelCurrent: @MainActor () -> Bool
    let onRevealPostedComment: @MainActor (
        _ postedRpid: Int,
        _ target: CommentResult.CommentItem?,
        _ model: VideoDetailViewModel,
        _ sourceIsCurrent: @escaping @MainActor () -> Bool
    ) -> Void

    func configuration(reduceTransparency: Bool, animated: Bool) -> CommentFeedPageController.Composer? {
        guard isEditorVisible(), model.hasCommentSource(for: requestedVideoID) else { return nil }
        let captured = composer.capture(model: model, requestedID: requestedVideoID)
        let draft = composer.draftAccess(for: captured, isCurrentModelAndVideo: isModelCurrent)
        let activation = composer.focus.command?.id
        let active = { composer.focus.command?.id == activation && isEditorVisible() && draft.isEditorCurrent() }
        let isCurrent = { composer.isExpanded && active() }
        let panel = CommentComposerPanelConfiguration(
            text: draft.text,
            pictures: draft.pictures,
            placeholder: captured.target.map { CommentComposerBar.replyPlaceholder(to: $0.member.uname) }
                ?? String(localized: "Write a comment..."),
            replyBanner: captured.target.map { CommentComposerBar.replyBannerText(for: $0.member.uname) },
            isSending: captured.isSending,
            sendError: nil,
            sendFeedback: captured.sendFeedback,
            cooldownDeadline: captured.sendCooldown.deadline,
            focusCommand: composer.focus.command,
            autoFocusOnAppear: composer.isExpanded && !captured.isSending,
            reduceTransparency: reduceTransparency,
            uploadScope: draft.uploadScope,
            isInteractionCurrent: isCurrent,
            savedSelection: draft.selection,
            readPictures: { draft.pictures },
            onTextChange: { if isCurrent() { draft.text = $0 } },
            onPicturesChange: { draft.pictures = $0 },
            onSelectionChange: { if isCurrent() { draft.selection = $0 } },
            onCancelReply: {
                guard isCurrent() else { return }
                composer.cancelReply(
                    captured: captured,
                    isCurrentModelAndVideo: isModelCurrent
                )
            },
            onCollapse: { if isCurrent() { composer.collapse() } },
            onSend: {
                guard isCurrent() else { return }
                composer.send(
                    model: model,
                    requestedVideoID: requestedVideoID,
                    isCurrentModelAndVideo: isModelCurrent,
                    isEditorVisible: isEditorVisible,
                    onReveal: onRevealPostedComment
                )
            },
            onCheckDelivery: {
                guard isCurrent() else { return }
                composer.collapse()
                if let request = model.prepareCommentRefresh(from: captured.source) {
                    Task {
                        guard await model.performCommentRequest(request), draft.isEditorCurrent() else { return }
                        captured.acknowledgeDeliveryCheck()
                    }
                }
            }
        )
        return .init(panel: panel, source: captured.context.sourceIdentity, account: captured.sessionGeneration,
                     expanded: composer.isExpanded, bezelAware: bezelAware, animated: animated) {
            if active(), !composer.isExpanded { composer.open() }
        }
    }
}
