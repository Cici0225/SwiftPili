import Foundation
import Observation

@MainActor
final class CommentThreadLoader {
    struct Input {
        let store: CommentThreadStore
        let context: CommentThreadStore.Context
        let target: Int?
        var owner: ObjectIdentifier?
        var isCurrent: () -> Bool = { true }
    }

    private var input: Input
    private let onChange: () -> Void
    private var task: Task<Void, Never>?
    private var clearTask: Task<Void, Never>?
    private var active = false
    private var finished = false
    private var waiting = false
    private var generation: UInt64?
    private var stalledPages = 0
    private var lastSignature: String?
    private var repeats = 0
    private(set) var locating = false
    private(set) var located: Int?
    private(set) var highlighted: Int?

    init(_ input: Input, onChange: @escaping () -> Void) {
        self.input = input
        self.onChange = onChange
    }

    func matches(_ other: Input) -> Bool {
        input.store === other.store && input.context.oid == other.context.oid
            && input.context.type == other.context.type && input.context.root.rpid == other.context.root.rpid
            && input.target == other.target && input.owner == other.owner
    }

    func update(_ next: Input, visible: Bool) {
        input = next
        if visible && next.isCurrent() { start() } else { stop() }
    }

    func start() {
        guard input.isCurrent() else { return }
        active = true
        guard !finished, task == nil, !waiting else { return }
        task = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.advance()
        }
    }

    func stop() {
        active = false
        task?.cancel()
        task = nil
        clearTask?.cancel()
        clearTask = nil
        locating = false
        highlighted = nil
    }

    private func advance() {
        guard active, input.isCurrent(), !finished else { return }
        let store = input.store
        if generation == nil { generation = store.requestGeneration }
        guard generation == store.requestGeneration, !store.commentsClosed else {
            finish(reason: "superseded-or-closed")
            return
        }
        // A visible row or a manual retry may already own the next page. Wait for
        // that request instead of counting a slow response as a stalled page.
        if store.isLoading || store.loadFeedback.failure != nil {
            waiting = true
            withObservationTracking {
                _ = store.loadingKind
                _ = store.loadFeedback.failure
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.waiting = false
                    if self.active { self.start() }
                }
            }
            if locating && store.loadFeedback.failure != nil {
                locating = false
                onChange()
            }
            return
        }
        if store.loadFeedback.hasLoaded {
            guard let target = input.target else { finished = true; return }
            if target == input.context.root.rpid || store.replies.contains(where: { $0.rpid == target }) {
                located = target
                highlighted = target
                finish(reason: "found")
                clearTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(2800)) } catch { return }
                    guard let self, self.active, self.input.isCurrent() else { return }
                    self.highlighted = nil
                    self.onChange()
                }
                return
            }
            if let total = store.totalReplies, store.replies.count >= total {
                finish(reason: "eof", unavailable: true)
                return
            }
            if !locating { locating = true; onChange() }
        }
        let context = input.context
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard self?.input.isCurrent() == true, self?.generation == store.requestGeneration else {
                self?.task = nil
                if self?.active == true { self?.advance() }
                return
            }
            let result = await store.loadMore(in: context)
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            guard self.active, self.input.isCurrent() else { return }
            guard self.generation == store.requestGeneration else { self.finish(reason: "superseded"); return }
            switch result {
            case .advanced:
                self.stalledPages = 0
                self.repeats = 0
                self.lastSignature = nil
            case .stalled(let signature):
                self.stalledPages += 1
                self.repeats = self.lastSignature == signature ? self.repeats + 1 : 0
                self.lastSignature = signature
                if self.repeats >= 2 || self.stalledPages > 3 {
                    self.finish(reason: "no-progress", unavailable: true)
                    return
                }
            case .skipped:
                if !store.isLoading { self.finish(reason: "eof", unavailable: true); return }
            case .failed: break // Resume when the user retries.
            case .closed, .superseded, .cancelled:
                self.finish(reason: "closed-or-cancelled")
                return
            }
            self.advance()
        }
    }

    private func finish(reason: String, unavailable: Bool = false) {
        finished = true
        locating = false
        if let target = input.target {
            PlayerLog.log("[CommentThread] highlight root=\(input.context.root.rpid) target=\(target) exit=\(reason) replies=\(input.store.replies.count)")
            if unavailable && active && input.isCurrent() {
                AppNoticeCenter.shared.show(String(localized: "Target reply is unavailable"), style: .warning)
            }
        }
        onChange()
    }
}
