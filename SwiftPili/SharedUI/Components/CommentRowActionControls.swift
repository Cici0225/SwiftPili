import Observation
import Foundation
import UIKit

// MARK: - CommentActionState

@MainActor
@Observable
final class CommentActionState {
    enum Presentation { case actions, otherReport, addKeyword }

    struct ReactionState: Equatable, Sendable {
        var liked: Bool
        var disliked: Bool
        var likeCount: Int
    }

    var isArmed = false
    var showActions = false
    var showReportReasons = false
    var showOtherReportPrompt = false
    var otherReportText = ""
    var showAddKeywordSheet = false
    var keywordDraft = ""
    var keywordDraftIsRegex = false
    var keywordSourceText = ""
    var reportResult: String?
    var blockResultSource: BlocklistManager.AccountSource?

    var likeInFlight = false
    var hateInFlight = false
    private var reactionCommentID: Int?
    private var reactionBaseline: ReactionState?
    private var reactionOverride: ReactionState?

    @ObservationIgnored var replyHandler: ((CommentResult.CommentItem) -> Void)?
    @ObservationIgnored private let service = CommentActionService()
    @ObservationIgnored private var pending: Presentation?

    @discardableResult
    func syncReplyHandler(_ handler: ((CommentResult.CommentItem) -> Void)?) -> Bool {
        replyHandler = handler
        return true
    }

    func arm() { isArmed = true }

    func present(_ presentation: Presentation) {
        if isArmed {
            apply(presentation)
        } else {
            pending = presentation
            isArmed = true
        }
    }

    func consumePending() {
        guard let presentation = pending else { return }
        pending = nil
        apply(presentation)
    }

    private func apply(_ presentation: Presentation) {
        switch presentation {
        case .actions: showActions = true
        case .otherReport: showOtherReportPrompt = true
        case .addKeyword: showAddKeywordSheet = true
        }
    }

    // MARK: - Like / Dislike (Mutually Exclusive)

    func currentReaction(for comment: CommentResult.CommentItem) -> ReactionState {
        let server = ReactionState(
            liked: comment.action == 1,
            disliked: comment.action == 2,
            likeCount: comment.like
        )
        if reactionCommentID == comment.rpid, let reactionOverride {
            if !likeInFlight && !hateInFlight {
                // Release the optimistic override once a refreshed server snapshot confirms
                // or moves past the pre-action baseline.
                if server == reactionOverride || (reactionBaseline != nil && server != reactionBaseline) {
                    return server
                }
            }
            return reactionOverride
        }
        return server
    }

    func toggleLike(for comment: CommentResult.CommentItem) {
        guard !likeInFlight, !hateInFlight else { return }
        guard service.isLoggedIn else {
            AppNoticeCenter.shared.show(String(localized: "Login required"), style: .warning)
            return
        }
        guard let oid = comment.oid else {
            PlayerLog.log("[Comment] like unavailable: reply \(comment.rpid) carries no oid")
            return
        }
        let server = ReactionState(
            liked: comment.action == 1,
            disliked: comment.action == 2,
            likeCount: comment.like
        )
        let previous = currentReaction(for: comment)
        let desiredLike = !previous.liked
        let nextCount = max(0, previous.likeCount + (desiredLike ? 1 : -1))
        let next = ReactionState(
            liked: desiredLike,
            disliked: desiredLike ? false : previous.disliked,
            likeCount: nextCount
        )
        if reactionCommentID != comment.rpid || reactionBaseline == nil || server != reactionBaseline {
            reactionBaseline = server
        }
        reactionCommentID = comment.rpid
        reactionOverride = next
        likeInFlight = true
        let target = CommentActionService.Target(oid: oid, type: comment.type ?? 1, rpid: comment.rpid)
        let rpid = comment.rpid
        Task {
            do {
                _ = try await CommentAPI.likeComment(
                    oid: target.oid,
                    type: target.type,
                    rpid: target.rpid,
                    like: desiredLike
                )
            } catch {
                if self.reactionCommentID == rpid {
                    self.reactionOverride = previous
                }
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    PlayerLog.log("[Comment] like failed: \(error)")
                    AppNoticeCenter.shared.showError(String(localized: "Like failed"))
                }
            }
            self.likeInFlight = false
        }
    }

    func toggleHate(for comment: CommentResult.CommentItem) {
        guard !hateInFlight, !likeInFlight else { return }
        guard service.isLoggedIn else {
            AppNoticeCenter.shared.show(String(localized: "Login required"), style: .warning)
            return
        }
        guard let oid = comment.oid else {
            PlayerLog.log("[Comment] hate unavailable: reply \(comment.rpid) carries no oid")
            return
        }
        let server = ReactionState(
            liked: comment.action == 1,
            disliked: comment.action == 2,
            likeCount: comment.like
        )
        let previous = currentReaction(for: comment)
        let desiredHate = !previous.disliked
        let nextCount = (desiredHate && previous.liked)
            ? max(0, previous.likeCount - 1)
            : previous.likeCount
        let next = ReactionState(
            liked: desiredHate ? false : previous.liked,
            disliked: desiredHate,
            likeCount: nextCount
        )
        if reactionCommentID != comment.rpid || reactionBaseline == nil || server != reactionBaseline {
            reactionBaseline = server
        }
        reactionCommentID = comment.rpid
        reactionOverride = next
        hateInFlight = true
        let target = CommentActionService.Target(oid: oid, type: comment.type ?? 1, rpid: comment.rpid)
        let rpid = comment.rpid
        Task {
            do {
                _ = try await CommentAPI.hateComment(
                    oid: target.oid,
                    type: target.type,
                    rpid: target.rpid,
                    hate: desiredHate
                )
            } catch {
                if self.reactionCommentID == rpid {
                    self.reactionOverride = previous
                }
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    PlayerLog.log("[Comment] hate failed: \(error)")
                    AppNoticeCenter.shared.showError(String(localized: "Dislike failed"))
                }
            }
            self.hateInFlight = false
        }
    }

    // MARK: - Local Content Filter Actions

    func toggleLocalBlockUser(for comment: CommentResult.CommentItem) {
        let store = LocalContentFilterStore.shared
        let rawName = comment.member.uname.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = rawName.isEmpty ? "UID \(comment.mid)" : rawName
        let mid = comment.mid
        let face = comment.member.avatar.httpsURL

        if store.isUPBlockedLocally(mid) {
            store.unblockUP(mid: mid)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            ContentFilterUndoToastCenter.shared.show(
                message: String(format: String(localized: "Unblocked user \"%@\" locally"), displayName),
                systemImage: "person.crop.circle.badge.checkmark"
            ) {
                store.blockUP(mid: mid, name: displayName, face: face)
            }
        } else {
            store.blockUP(mid: mid, name: displayName, face: face)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            ContentFilterUndoToastCenter.shared.show(
                message: String(format: String(localized: "Locally blocked user \"%@\""), displayName),
                systemImage: "person.slash"
            ) {
                store.unblockUP(mid: mid)
            }
        }
    }

    func presentAddKeywordSheet(for comment: CommentResult.CommentItem) {
        let trimmed = comment.content.displayMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        keywordSourceText = trimmed
        keywordDraft = trimmed.count <= 20 ? trimmed : ""
        keywordDraftIsRegex = false
        present(.addKeyword)
    }

    // MARK: - Cloud Report / Delete / Blacklist

    func submitReport(reason: Int, for comment: CommentResult.CommentItem) {
        if reason == 0 {
            present(.otherReport)
        } else if let oid = comment.oid {
            report(oid: oid, reason: reason, comment: comment)
        }
    }

    func report(oid: Int, reason: Int, content: String = "", comment: CommentResult.CommentItem) {
        arm()
        Task {
            let target = CommentActionService.Target(oid: oid, type: comment.type ?? 1, rpid: comment.rpid)
            let outcome = await service.report(target, reason: reason, content: content)
            blockResultSource = nil
            switch outcome {
            case .success:
                reportResult = String(localized: "Report submitted")
            case .failure(let error):
                reportResult = String(localized: "Report failed: \(error.localizedDescription)")
            }
        }
    }

    func deleteOwn(oid: Int, comment: CommentResult.CommentItem, onDelete: (() -> Void)?) {
        arm()
        Task {
            let target = CommentActionService.Target(oid: oid, type: comment.type ?? 1, rpid: comment.rpid)
            switch await service.delete(target) {
            case .success:
                onDelete?()
            case .failure(let error):
                blockResultSource = nil
                reportResult = String(localized: "Delete failed: \(error.localizedDescription)")
            }
        }
    }

    func setBlocked(_ blocked: Bool, for comment: CommentResult.CommentItem) {
        arm()
        switch service.prepareBlocked(blocked, mid: comment.mid) {
        case .busy:
            return
        case .authRequired:
            blockResultSource = nil
            reportResult = String(localized: "Operation failed: \(BiliError.authRequired.localizedDescription)")
        case .admitted(let request):
            Task {
                let outcome = await service.setBlocked(request)
                guard request.source == BlocklistManager.AccountSource.capture() else { return }
                if case .failed(let error) = outcome, !error.isCancellation, !Task.isCancelled {
                    blockResultSource = request.source
                    reportResult = String(localized: "Operation failed: \(error.localizedDescription)")
                }
            }
        }
    }
}
