import Foundation

@MainActor
final class DanmakuGlobalCloud {
    typealias Source = BlocklistManager.AccountSource
    typealias Rule = CloudDanmakuFilterRule

    struct Client {
        var account: @MainActor () -> Source? = { Source.capture() }
        var fetch: @MainActor () async throws -> [Rule] = { try await DanmakuAPI.getUserFilters() }
        var delete: @MainActor (Int) async throws -> Void = { try await DanmakuAPI.deleteUserFilter(id: $0) }
        var add: @MainActor (Rule.RuleKind, String) async throws -> Void = {
            try await DanmakuAPI.addUserFilter(type: $0, filter: $1)
        }
    }

    private let client: Client
    private let defaults: UserDefaults
    private var loaded = false
    private var snapshot: [Rule] = []
    private var deletions: [Int: Task<Void, Never>] = [:]
    private var refreshAfterDeletes = false
    private(set) var source: Source?
    private(set) var rules: [Rule] = []
    private(set) var failure: String?
    private(set) var loadTask: Task<Void, Never>?
    var changed: (() -> Void)?
    var didAdd: ((Rule.RuleKind, String) -> Void)?
    var didDelete: ((Bool) -> Void)?

    init(defaults: UserDefaults, client: Client) {
        self.defaults = defaults
        self.client = client
    }

    func admits(_ account: Source) -> Bool {
        source == account && DanmakuFeatureGate.isEnabled(defaults) && client.account() == account
    }

    func sync() {
        let current = DanmakuFeatureGate.isEnabled(defaults) ? client.account() : nil
        guard current != source else { return }
        reset()
        source = current
        if current == nil { changed?() } else { refresh() }
    }

    func reset() {
        loadTask?.cancel()
        loadTask = nil
        for task in deletions.values { task.cancel() }
        deletions.removeAll()
        refreshAfterDeletes = false
        source = nil
        snapshot = []
        rules = []
        loaded = false
        failure = nil
    }

    var initialLoad: Bool { !loaded && loadTask != nil }

    func refresh() {
        guard let source, admits(source) else { return }
        // A pre-delete response must not bring a successfully removed rule back.
        guard deletions.isEmpty else { refreshAfterDeletes = true; return }
        loadTask?.cancel()
        failure = nil
        loadTask = Task { [weak self, client] in
            guard !Task.isCancelled, self?.admits(source) == true else { return }
            do {
                let result = try await client.fetch()
                guard let self, !Task.isCancelled, admits(source) else { return }
                snapshot = result
                rules = result
                loaded = true
            } catch {
                guard let self, !Task.isCancelled, admits(source) else { return }
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    failure = error.localizedDescription
                    PlayerLog.log("[DanmakuSettings] load cloud filters failed: \(error)")
                }
            }
            self?.loadTask = nil
            self?.changed?()
        }
        changed?()
    }

    @discardableResult
    func delete(_ rule: Rule, for account: Source) -> Task<Void, Never>? {
        guard admits(account), rule.id > 0, rules.contains(rule), deletions[rule.id] == nil else { return nil }
        if loadTask != nil {
            loadTask?.cancel()
            loadTask = nil
            refreshAfterDeletes = true
        }
        let task = Task { [weak self, client] in
            guard !Task.isCancelled, self?.admits(account) == true else { return }
            do {
                try await client.delete(rule.id)
                guard let self, !Task.isCancelled, admits(account) else { return }
                snapshot.removeAll { $0.id == rule.id }
                didDelete?(true)
            } catch {
                guard let self, !Task.isCancelled, admits(account) else { return }
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    PlayerLog.log("[DanmakuSettings] delete cloud filter \(rule.id) failed: \(error)")
                    didDelete?(false)
                }
            }
            guard let self, !Task.isCancelled, admits(account) else { return }
            deletions[rule.id] = nil
            // Roll back only this ID, keeping the original order and other pending deletions.
            rules = snapshot.filter { deletions[$0.id] == nil }
            if deletions.isEmpty && refreshAfterDeletes {
                refreshAfterDeletes = false
                refresh()
            } else {
                changed?()
            }
        }
        deletions[rule.id] = task
        rules.removeAll { $0.id == rule.id }
        changed?()
        return task
    }

    func add(_ kind: Rule.RuleKind, pattern: String, for account: Source) async throws {
        guard !Task.isCancelled, admits(account) else { throw CancellationError() }
        try await client.add(kind, pattern)
        guard !Task.isCancelled, admits(account) else { throw CancellationError() }
        didAdd?(kind, pattern)
        refresh()
    }
}
