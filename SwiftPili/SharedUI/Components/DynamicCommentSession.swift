import Foundation
import Observation

@MainActor
@Observable
final class DynamicCommentSession {
    struct Source: Hashable {
        let dynamicID: String?
        let oid: Int
        let type: Int
    }

    typealias Loader = @MainActor (Source, CommentSort, Int) async throws(BiliError) -> CommentResult
    let source: Source?
    private let account = AuthManager.shared.sessionGeneration
    private let loader: Loader
    private(set) var comments: [CommentResult.CommentItem] = []
    private(set) var total = 0
    private(set) var sort: CommentSort = .top
    private(set) var feedback = CommentLoadFeedback()
    private(set) var closed = false
    private(set) var lineage: UUID?
    private(set) var hasMore = true
    private var active: FeedLoadToken?
    private var committedSort: CommentSort = .top
    private var page = 1
    private let admission = FeedLoadAdmissionGate()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var retired = false
    @ObservationIgnored private weak var owner: AnyObject?

    init(source: Source?, loader: @escaping Loader = DynamicCommentSession.fetch) {
        self.source = source
        self.loader = loader
    }

    private static func fetch(_ source: Source, _ sort: CommentSort, _ page: Int) async throws(BiliError) -> CommentResult {
        try await CommentAPI.getComments(oid: source.oid, type: source.type, sort: sort.apiValue, pn: page)
    }

    var isLoading: Bool { active != nil }
    var isCurrent: Bool { !retired && account == AuthManager.shared.sessionGeneration }

    func owns(_ page: AnyObject) -> Bool { isCurrent && owner === page }
    var showsSkeletons: Bool {
        !closed && comments.isEmpty && (isLoading || (!feedback.hasLoaded && feedback.failure == nil))
    }

    func attach(_ owner: AnyObject) {
        self.owner = owner
        retired = false
    }

    @discardableResult
    func start() -> Task<Void, Never>? {
        guard !feedback.hasLoaded, feedback.failure == nil else { return nil }
        return loadNext(lineage: nil)
    }

    @discardableResult
    func loadNext(lineage expected: UUID?) -> Task<Void, Never>? {
        guard isCurrent, source != nil, !closed, expected == lineage, hasMore, active == nil,
              let token = admission.admit(kind: page == 1 ? .initial : .pagination, cursor: "page:\(page)") else { return nil }
        return request(token, page: page, sort: sort)
    }

    @discardableResult
    func retry(lineage expected: UUID?) -> Task<Void, Never>? {
        guard expected == lineage, !isLoading else { return nil }
        return feedback.failure == .pagination ? loadNext(lineage: expected) : refresh()
    }

    @discardableResult
    func refresh(sort requested: CommentSort? = nil) -> Task<Void, Never>? {
        guard isCurrent, source != nil else { return nil }
        if let requested, requested == sort { return nil }
        loadTask?.cancel()
        let token = admission.supersedeAndAdmit(kind: .refresh, cursor: "page:1")
        return request(token, page: 1, sort: requested ?? sort)
    }

    func stop(owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        retired = true
        admission.supersede()
        loadTask?.cancel()
        loadTask = nil
        active = nil
        sort = committedSort
    }

    func remove(_ id: Int, lineage expected: UUID?) {
        guard isCurrent, expected == lineage, let index = comments.firstIndex(where: { $0.rpid == id }) else { return }
        comments.remove(at: index)
        total = max(0, total - 1)
    }

    func insertAccepted(_ comment: CommentResult.CommentItem) {
        guard isCurrent, !closed, comments.insertAcceptedTopLevelCommentIfNeeded(comment) else { return }
        total += 1
    }

    private func request(_ token: FeedLoadToken, page: Int, sort: CommentSort) -> Task<Void, Never> {
        active = token
        self.sort = sort
        feedback.started()
        let task = Task { [weak self] in
            guard let self, let source, active == token else { return }
            await load(source, token: token, page: page, sort: sort)
        }
        loadTask = task
        return task
    }

    private func load(_ source: Source, token: FeedLoadToken, page: Int, sort: CommentSort) async {
        var succeeded = false
        defer {
            admission.finish(token, succeeded: succeeded)
            if active == token {
                if !succeeded { self.sort = committedSort }
                active = nil
                loadTask = nil
            }
        }
        guard isCurrent, !Task.isCancelled else { return }
        do {
            let result = try await loader(source, sort, page)
            guard isCurrent, active == token, !Task.isCancelled else { return }
            if page == 1 {
                comments = FeedCollectionPolicy.replaceDeduplicated(result.repliesWithPinned, id: \.rpid)
                lineage = UUID()
                committedSort = sort
            } else {
                FeedCollectionPolicy.appendDeduplicated(to: &comments, incoming: result.replies ?? [], id: \.rpid)
            }
            closed = false
            total = result.page?.count ?? total
            hasMore = result.cursorIsEnd != true && !(result.replies ?? []).isEmpty
            self.page = page + 1
            feedback.succeeded()
            succeeded = true
        } catch {
            guard isCurrent, active == token, !Task.isCancelled, !error.isCancellation else { return }
            feedback.failed(page: page)
            if case .apiError(let code, _) = error, code == 12002 || code == 12061 { closed = true }
            PlayerLog.log("[DynamicComments] load failed: \(error)")
        }
    }
}
