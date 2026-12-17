import Foundation
import Observation
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite(.serialized)
struct BlockedUsersPageTests {
    private let first = IndexPath(row: 0, section: 0)

    private func user(_ mid: Int) -> BlacklistResult.BlockedUser {
        .init(mid: mid, uname: nil, face: nil, sign: nil, mtime: nil)
    }

    private func show(_ model: BlockedUsersListModel) -> BlockedUsersPageController {
        let page = BlockedUsersPageController(model: model)
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        return page
    }

    private func feedback(_ page: BlockedUsersPageController) -> UIContentUnavailableConfiguration? {
        guard let view = page.tableView.tableHeaderView as? UIContentUnavailableView else { return nil }
        let configuration: any UIContentConfiguration = view.configuration
        return configuration as? UIContentUnavailableConfiguration
    }

    private func waitForUpdate(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition(), ContinuousClock.now < deadline { await Task.yield() }
        try #require(condition())
    }

    @Test func firstPageRetryIsBoundToItsFailureAndEmptyPageCanRefresh() async throws {
        let store = BlockedUsersTestStore()
        let model = BlockedUsersListModel(blocklist: store)
        store.fetch = { _ in throw URLError(.timedOut) }
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { feedback(page)?.text == String(localized: "Load Failed") }
        let error = try #require(feedback(page))
        #expect(error.secondaryText == model.loadFailure?.message)
        let retry = try #require(error.buttonProperties.primaryAction)
        store.fetch = { _ in .init(list: [], total: 0) }
        UIButton().sendAction(retry)
        await page.loadTask?.value
        try await waitForUpdate { feedback(page)?.text == String(localized: "No Blocked Users") }
        UIButton().sendAction(retry)
        #expect(page.loadTask == nil)
        #expect(store.pages == [1, 1])
        let control = try #require(page.refreshControl)
        store.fetch = { _ in .init(list: [user(10)], total: 1) }
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        await page.loadTask?.value
        try await waitForUpdate { page.tableView.numberOfRows(inSection: 0) == 1 }
        #expect(page.tableView.tableHeaderView == nil)
        #expect(!control.isRefreshing)
        #expect(store.pages == [1, 1, 1])
        #expect(store.cacheLoads == 3)
    }

    @Test func lastRowPagesOnceAndRetryKeepsCursorAndExistingRows() async throws {
        let store = BlockedUsersTestStore()
        let model = BlockedUsersListModel(blocklist: store)
        let size = UserAPI.blockedUsersPageSize
        store.fetch = { page in
            guard page == 1 else { throw URLError(.notConnectedToInternet) }
            return .init(list: (1...size).map { user($0) }, total: size + 2)
        }
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { page.tableView.numberOfRows(inSection: 0) == size }
        func display(_ row: Int) {
            page.tableView(page.tableView, willDisplay: UITableViewCell(), forRowAt: .init(row: row, section: 0))
        }
        display(0)
        #expect(page.loadTask == nil)
        display(size - 1)
        display(size - 1)
        await page.loadTask?.value
        let failure = try #require(model.loadFailure)
        #expect(failure.page == 2 && !failure.replacing)
        #expect(page.tableView.numberOfRows(inSection: 0) == size)
        #expect(page.tableView.tableHeaderView == nil)
        #expect(page.tableView.numberOfSections == 2)
        display(size - 1)
        #expect(page.loadTask == nil)
        store.fetch = { _ in .init(list: [user(size), user(size + 1)], total: size + 1) }
        await model.loadMore(retrying: failure)
        #expect(store.pages == [1, 2, 2])
        #expect(model.users.map(\.mid) == Array(1...(size + 1)))
        try await waitForUpdate { page.tableView.numberOfSections == 1 }
        store.fetch = { _ in throw URLError(.timedOut) }
        await model.refresh()
        let refreshFailure = try #require(model.loadFailure)
        #expect(refreshFailure.replacing && refreshFailure.page == 1)
        await model.loadMore(retrying: failure)
        #expect(model.loadFailure == refreshFailure && model.users.count == size + 1)
        store.fetch = { _ in .init(list: [user(8)], total: 1) }
        await model.loadMore(retrying: refreshFailure)
        #expect(model.users.map(\.mid) == [8])
        #expect(store.pages == [1, 2, 2, 1, 1])
    }

    @Test func buttonAndSwipeShareAdmissionAndAcceptedUnblockRewindsThePage() async throws {
        let store = BlockedUsersTestStore()
        let model = BlockedUsersListModel(blocklist: store)
        let size = UserAPI.blockedUsersPageSize
        store.fetch = { _ in .init(list: (1...size).map { user($0) }, total: size + 1) }
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { page.tableView.numberOfRows(inSection: 0) == size }
        let table = page.tableView!
        let cell = try #require(page.tableView(table, cellForRowAt: first) as? BlockedUsersCell)
        #expect(cell.accessibilityLabel == "1")
        let swipe = try #require(page.tableView(table, trailingSwipeActionsConfigurationForRowAt: first)?.actions.first)
        #expect(swipe.title == String(localized: "Unblock"))
        store.fetch = { _ in .init(list: [user(1), user(size + 1)], total: size) }
        swipe.handler(swipe, cell) { accepted in #expect(accepted) }
        #expect(model.isBusy)
        #expect(page.tableView(table, trailingSwipeActionsConfigurationForRowAt: first) == nil)
        cell.unblock.sendActions(for: .touchUpInside)
        try await waitForUpdate { model.users.last?.mid == size + 1 && !model.isBusy }
        #expect(store.unblocks == [1])
        #expect(store.pages == [1, 1])
        #expect(model.users.map(\.mid) == Array(2...(size + 1)))
        cell.unblock.sendActions(for: .touchUpInside)
        #expect(store.unblocks == [1])
    }

    @Test func externalMembershipChangeInvalidatesFailureAndReplacesRows() async throws {
        let store = BlockedUsersTestStore()
        let model = BlockedUsersListModel(blocklist: store)
        store.fetch = { _ in .init(list: [user(3)], total: 1) }
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        store.fetch = { _ in throw URLError(.timedOut) }
        await model.refresh()
        let failure = try #require(model.loadFailure)
        store.fetch = { _ in .init(list: [user(9)], total: 1) }
        store.acceptChange(9, blocked: true)
        try await waitForUpdate { model.users.first?.mid == 9 && !model.isBusy }
        #expect(model.loadFailure == nil && model.users.count == 1)
        await model.loadMore(retrying: failure)
        #expect(store.pages == [1, 1, 1])
    }

    @Test func failedUnblockPreservesRowAndRetiredSessionCannotNavigateOrWrite() async throws {
        let store = BlockedUsersTestStore()
        store.fetch = { _ in .init(list: [user(42)], total: 1) }
        store.unblockError = .authRequired
        let model = BlockedUsersListModel(blocklist: store)
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { page.tableView.numberOfRows(inSection: 0) == 1 }
        let cell = try #require(page.tableView(page.tableView, cellForRowAt: first) as? BlockedUsersCell)
        var opened: [Int] = []
        page.openUser = { opened.append($0) }
        page.tableView(page.tableView, didSelectRowAt: first)
        cell.unblock.sendActions(for: .touchUpInside)
        try await waitForUpdate { model.actionError != nil && !model.isBusy }
        #expect(model.actionError == BiliError.authRequired.localizedDescription)
        #expect(model.users.map(\.mid) == [42])
        model.clearActionError()
        store.currentAccount = .init(mid: "10", identityRevision: 1, sessionGeneration: UUID())
        page.tableView(page.tableView, didSelectRowAt: first)
        cell.unblock.sendActions(for: .touchUpInside)
        try await waitForUpdate { page.tableView.numberOfRows(inSection: 0) == 0 }
        let config = try #require(feedback(page))
        #expect(config.text == String(localized: "Sign In Required"))
        #expect(opened == [42] && store.unblocks == [42])
        #expect(store.pages == [1])
    }

    @Test func signOutDuringReadDiscardsTheResponseAndStopsRefresh() async throws {
        let store = BlockedUsersTestStore()
        store.fetch = { [weak store] _ in
            store?.currentAccount = nil
            return .init(list: [user(21)], total: 1)
        }
        let model = BlockedUsersListModel(blocklist: store)
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { feedback(page)?.text == String(localized: "Sign In Required") }
        #expect(model.users.isEmpty && !model.hasLoaded && model.loadFailure == nil)
        let control = try #require(page.refreshControl)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        #expect(!control.isRefreshing && page.loadTask == nil)
        #expect(store.pages == [1])
    }

    @Test func filteredPageOffersManualContinuationAndTeardownCancelsTheRead() async throws {
        let store = BlockedUsersTestStore()
        let size = UserAPI.blockedUsersPageSize
        store.acceptChange(1, blocked: false)
        store.fetch = { _ in .init(list: Array(repeating: user(1), count: size), total: size + 1) }
        let model = BlockedUsersListModel(blocklist: store)
        let page = show(model)
        defer { page.tearDown() }
        await page.loadTask?.value
        try await waitForUpdate { feedback(page)?.button.title == String(localized: "More") }
        let config = try #require(feedback(page))
        let action = try #require(config.buttonProperties.primaryAction)
        var resume: CheckedContinuation<BlacklistResult, Never>?
        store.fetch = { _ in await withCheckedContinuation { resume = $0 } }
        UIButton().sendAction(action)
        let task = try #require(page.loadTask)
        try await waitForUpdate { resume != nil }
        page.tearDown()
        resume?.resume(returning: .init(list: [user(2)], total: size + 1))
        await task.value
        UIButton().sendAction(action)
        #expect(task.isCancelled && page.loadTask == nil)
        #expect(model.users.isEmpty && model.loadFailure == nil)
        #expect(store.pages == [1, 2])
    }
}

@MainActor
@Observable
private final class BlockedUsersTestStore: BlockedUsersStore {
    var currentAccount: BlocklistManager.AccountSource? = .init(mid: "10", identityRevision: 1, sessionGeneration: UUID())
    var pending = false
    var unblockError: BiliError?
    var pages: [Int] = []
    var unblocks: [Int] = []
    var cacheLoads = 0
    var fetch: @MainActor (Int) async throws -> BlacklistResult = { _ in .init(list: [], total: 0) }
    private var changes: [BlocklistManager.AcceptedChange] = []

    var membershipReceipt: BlocklistManager.MembershipReceipt? {
        currentAccount.map { .init(source: $0, revision: UInt64(changes.count), replacementRevision: 0) }
    }

    func captureMembership() -> BlocklistManager.MembershipReceipt? { membershipReceipt }
    func hasPendingMutations(for source: BlocklistManager.AccountSource) -> Bool { pending && source == currentAccount }
    func loadIfNeeded() async { cacheLoads += 1 }

    func fetchBlockedUsers(page: Int) async throws -> BlacklistResult {
        pages.append(page)
        return try await fetch(page)
    }

    func acceptedChanges(after revision: UInt64, for source: BlocklistManager.AccountSource) -> [BlocklistManager.AcceptedChange] {
        changes.filter { $0.revision > revision && $0.source == source }
    }

    func acceptedChange(mid: Int) -> BlocklistManager.AcceptedChange? {
        changes.last { $0.mid == mid && $0.source == currentAccount }
    }

    @discardableResult
    func acceptChange(_ mid: Int, blocked: Bool) -> BlocklistManager.AcceptedChange {
        let change = BlocklistManager.AcceptedChange(id: UUID(), source: currentAccount!, mid: mid,
                                                     blocked: blocked, revision: UInt64(changes.count + 1))
        changes.append(change)
        return change
    }

    func prepareUnblock(mid: Int) -> (@MainActor () async -> BlocklistManager.MutationOutcome)? {
        guard !pending else { return nil }
        pending = true
        unblocks.append(mid)
        return { [self] in
            defer { pending = false }
            if let unblockError { return .failed(unblockError) }
            return .accepted(acceptChange(mid, blocked: false))
        }
    }
}
