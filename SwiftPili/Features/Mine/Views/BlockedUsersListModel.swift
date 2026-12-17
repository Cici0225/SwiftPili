import Foundation
import Observation

@MainActor
protocol BlockedUsersStore: AnyObject {
    var currentAccount: BlocklistManager.AccountSource? { get }
    var membershipReceipt: BlocklistManager.MembershipReceipt? { get }
    func captureMembership() -> BlocklistManager.MembershipReceipt?
    func hasPendingMutations(for source: BlocklistManager.AccountSource) -> Bool
    func acceptedChanges(after revision: UInt64, for source: BlocklistManager.AccountSource) -> [BlocklistManager.AcceptedChange]
    func acceptedChange(mid: Int) -> BlocklistManager.AcceptedChange?
    func prepareUnblock(mid: Int) -> (@MainActor () async -> BlocklistManager.MutationOutcome)?
    func fetchBlockedUsers(page: Int) async throws -> BlacklistResult
    func loadIfNeeded() async
}

extension BlocklistManager: BlockedUsersStore {
    var currentAccount: AccountSource? { AccountSource.capture() }

    func fetchBlockedUsers(page: Int) async throws -> BlacklistResult {
        try await UserAPI.getBlacklist(pn: page)
    }

    func prepareUnblock(mid: Int) -> (@MainActor () async -> MutationOutcome)? {
        guard case .admitted(let request) = prepareMutation(false, mid: mid) else { return nil }
        return { await self.execute(request) }
    }
}

@MainActor
@Observable
final class BlockedUsersListModel {
    struct LoadFailure: Equatable {
        let id = UUID()
        let page: Int
        let replacing: Bool
        let message: String
    }

    struct LoadIdentity: Hashable {
        let membership: BlocklistManager.MembershipReceipt?
        let mutationPending: Bool
    }

    private(set) var users: [BlacklistResult.BlockedUser] = []
    private(set) var hasLoaded = false
    private(set) var hasMore = true
    private(set) var loadFailure: LoadFailure?
    private(set) var actionError: String?
    var isBusy: Bool { loadID != nil || hasPendingMutation }
    var isSignedIn: Bool { source != nil && source == blocklist.currentAccount }
    var loadIdentity: LoadIdentity {
        LoadIdentity(membership: blocklist.membershipReceipt, mutationPending: hasPendingMutation)
    }
    private let blocklist: any BlockedUsersStore
    private let source: BlocklistManager.AccountSource?
    private var page = 1
    private var loadID: UUID?
    private var observedMembership: BlocklistManager.MembershipReceipt?
    private var needsReplacement = false
    @ObservationIgnored private var loadWork: Task<Void, Never>?

    init(blocklist: any BlockedUsersStore = BlocklistManager.shared) {
        self.blocklist = blocklist
        source = blocklist.captureMembership()?.source
    }

    private var hasPendingMutation: Bool {
        source.map { blocklist.hasPendingMutations(for: $0) } ?? false
    }

    func loadBlocklistIfNeeded() async {
        guard !Task.isCancelled, isSignedIn else { return }
        await blocklist.loadIfNeeded()
    }

    func clearActionError() { actionError = nil }

    func refresh() async {
        guard !Task.isCancelled, isSignedIn else { return }
        reconcileAcceptedChanges()
        guard !hasPendingMutation else { return }
        loadWork?.cancel()
        let id = UUID()
        let previousFailure = loadFailure
        let membership = observedMembership
        loadID = id
        loadFailure = nil
        let work = Task {
            await fetchPage(1, replacing: true, membership: membership, id: id)
        }
        loadWork = work
        defer {
            if loadID == id {
                loadID = nil
                loadWork = nil
                if Task.isCancelled, !hasLoaded, users.isEmpty, loadFailure == nil {
                    loadFailure = previousFailure
                }
            }
        }
        await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    func loadMore(retrying failure: LoadFailure? = nil) async {
        guard !Task.isCancelled, isSignedIn else { return }
        reconcileAcceptedChanges()
        guard !hasPendingMutation else { return }
        if let failure, failure.replacing {
            guard loadFailure == failure, loadID == nil || loadWork?.isCancelled == true else { return }
            await refresh()
            return
        }
        guard hasMore || needsReplacement else { return }
        if let failure {
            guard loadFailure == failure, failure.replacing == needsReplacement,
                  failure.page == (needsReplacement ? 1 : page) else { return }
        } else if loadFailure != nil {
            return
        }
        guard loadID == nil || loadWork?.isCancelled == true else { return }
        loadWork?.cancel()
        let id = UUID()
        let requestedPage = needsReplacement ? 1 : page
        let replacing = needsReplacement
        let membership = observedMembership
        loadID = id
        loadFailure = nil
        let work = Task {
            await fetchPage(requestedPage, replacing: replacing, membership: membership, id: id)
        }
        loadWork = work
        defer {
            if loadID == id {
                loadID = nil
                loadWork = nil
            }
        }
        await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    @discardableResult
    func startUnblock(mid: Int) -> Bool {
        guard isSignedIn, !isBusy, users.contains(where: { $0.mid == mid }),
              let execute = blocklist.prepareUnblock(mid: mid) else { return false }
        actionError = nil
        // An admitted mutation must finish even if the page disappears.
        Task {
            let outcome = await execute()
            guard isSignedIn else { return }
            switch outcome {
            case .accepted:
                reconcileAcceptedChanges()
            case .failed(let error):
                guard !Task.isCancelled, shouldPresent(error) else { return }
                actionError = error.localizedDescription
                PlayerLog.log("[Blacklist] unblock failed: \(error)")
            case .retired:
                break
            }
        }
        return true
    }

    private func reconcileAcceptedChanges() {
        guard let source, let receipt = blocklist.captureMembership(), receipt.source == source,
              observedMembership != receipt else { return }
        let previousRevision = observedMembership?.revision ?? 0
        let changes = blocklist.acceptedChanges(after: previousRevision, for: source)
        let unblocked = Set(changes.filter { !$0.blocked }.map(\.mid))
        users.removeAll { unblocked.contains($0.mid) }
        if hasMore, !unblocked.isEmpty {
            let shiftedPages = (unblocked.count + UserAPI.blockedUsersPageSize - 1) / UserAPI.blockedUsersPageSize
            page = max(1, page - shiftedPages)
        }
        let invalidatedSnapshot = receipt.replacementRevision > (observedMembership?.replacementRevision ?? 0)
        if changes.contains(where: \.blocked) || invalidatedSnapshot {
            needsReplacement = true
        }
        loadWork?.cancel()
        loadWork = nil
        loadID = nil
        loadFailure = nil
        observedMembership = receipt
    }

    private func fetchPage(
        _ requestedPage: Int, replacing: Bool,
        membership: BlocklistManager.MembershipReceipt?, id: UUID
    ) async {
        guard isCurrentLoad(id, membership: membership) else { return }
        do {
            let result = try await blocklist.fetchBlockedUsers(page: requestedPage)
            guard isCurrentLoad(id, membership: membership) else { return }
            guard let fresh = result.list else {
                throw BiliError.decodingFailed(CocoaError(.coderReadCorrupt))
            }
            var retained = replacing ? [] : Set(users.map(\.mid))
            let accepted = fresh.filter {
                blocklist.acceptedChange(mid: $0.mid)?.blocked != false
                    && retained.insert($0.mid).inserted
            }
            if replacing { users = accepted } else { users.append(contentsOf: accepted) }
            hasMore = fresh.count >= UserAPI.blockedUsersPageSize
                && (result.total.map { requestedPage * UserAPI.blockedUsersPageSize < $0 } ?? true)
            page = requestedPage + 1
            hasLoaded = true
            needsReplacement = false
        } catch {
            guard isCurrentLoad(id, membership: membership), shouldPresent(error) else { return }
            loadFailure = LoadFailure(page: requestedPage, replacing: replacing, message: error.localizedDescription)
            PlayerLog.log("[Blacklist] load failed: \(error)")
        }
    }

    private func isCurrentLoad(_ id: UUID, membership: BlocklistManager.MembershipReceipt?) -> Bool {
        !Task.isCancelled && isSignedIn && loadID == id && !hasPendingMutation
            && blocklist.membershipReceipt == membership
    }

    private func shouldPresent(_ error: any Error) -> Bool {
        !(error is CancellationError) && (error as? BiliError)?.isCancellation != true
    }
}
