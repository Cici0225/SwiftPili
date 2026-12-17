import Foundation
import Testing
import UIKit
@testable import SwiftPili

@Suite("RootDetailPresentationState")
@MainActor
struct RootDetailPresentationStateTests {
    @Test func closeItemPreservesOtherButtonsAndRejectsRetiredActions() throws {
        let root = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        let other = UIBarButtonItem()
        root.navigationItem.leftBarButtonItem = other
        let close = DetailRootCloseItem()
        var calls = 0
        close.update(owner: root) { calls += 10 }
        let action = try #require(root.navigationItem.leftBarButtonItem?.primaryAction)
        close.update(owner: root) { calls += 1 }
        #expect(root.navigationItem.leftBarButtonItems?.count == 2)
        UIButton().sendAction(action)
        #expect(calls == 1)
        navigation.pushViewController(UIViewController(), animated: false)
        UIButton().sendAction(action)
        close.detach()
        #expect(root.navigationItem.leftBarButtonItems == [other])
        navigation.popViewController(animated: false)
        close.update(owner: root) { calls += 100 }
        UIButton().sendAction(action)
        #expect(calls == 1)
        close.detach()
    }

    private func makeDetailNavigation(
        routes: [Route],
        tab: AppTab = .home,
        sidebarID: String? = nil
    ) -> DetailNavigation {
        guard let nav = DetailNavigation(stack: routes, tab: tab, sidebarID: sidebarID) else {
            preconditionFailure("Expected at least one detail route in stack")
        }
        return nav
    }

    @Test func coverLinksFollowPresentationRatherThanRootReplacement() throws {
        let state = RootDetailPresentationState()
        func present(_ id: Int) {
            let input = RootDetailPresentationState.Input(
                navigation: makeDetailNavigation(routes: [.articleReader(id)]),
                navigationRevision: 1, accountRevision: 1, isEligible: true)
            state.reconcile(input, entryAnimation: nil, exitAnimation: nil, currentInput: { input })
        }
        present(99)
        let first = try #require(state.coverLinks)
        let context = first.capture()
        let cycle = state.coverCycle
        present(100)
        #expect(state.coverLinks === first && context.isCurrent())
        let exit = RootDetailPresentationState.Input(navigation: nil, navigationRevision: 2,
                                                     accountRevision: 1, isEligible: true)
        state.reconcile(exit, entryAnimation: nil, exitAnimation: nil, currentInput: { exit })
        present(100)
        let second = try #require(state.coverLinks)
        #expect(!context.isCurrent() && first !== second)
        state.noteCoverDismissed(currentInput: exit, cycle: cycle)
        #expect(state.coverLinks === second && second.capture().isCurrent())
        state.detach()
        #expect(state.coverLinks == nil && !second.capture().isCurrent())
    }

    @Test func lateDismissCannotReleaseReopenedCoverDuringExit() {
        let state = RootDetailPresentationState()
        let navigation = makeDetailNavigation(routes: [.articleReader(99)])
        let input = RootDetailPresentationState.Input(navigation: navigation, navigationRevision: 1,
                                                       accountRevision: 1, isEligible: true)
        let exit = RootDetailPresentationState.Input(navigation: nil, navigationRevision: 2,
                                                      accountRevision: 1, isEligible: true)
        func presentAndExit() -> UInt64 {
            state.reconcile(input, entryAnimation: nil, exitAnimation: nil, currentInput: { input })
            state.retainCover(navigation.root, generation: state.generation)
            state.reconcile(exit, entryAnimation: nil, exitAnimation: nil, currentInput: { exit })
            return state.coverCycle
        }
        let previous = presentAndExit()
        let current = presentAndExit()
        state.noteCoverDismissed(currentInput: exit, cycle: previous)
        #expect(state.coverRoot == navigation.root)
        state.noteCoverDismissed(currentInput: exit, cycle: current)
        #expect(state.coverRoot == nil)
    }

    @Test func mountedRootSurvivesExitUntilDismissAndRejectsLateAppearance() {
        let state = RootDetailPresentationState()
        let navigation = makeDetailNavigation(routes: [.articleReader(99), .articleReader(100)])
        let input = RootDetailPresentationState.Input(navigation: navigation, navigationRevision: 1,
                                                       accountRevision: 1, isEligible: true)
        state.reconcile(input, entryAnimation: nil, exitAnimation: nil, currentInput: { input })
        let generation = state.generation
        let root = navigation.root
        state.retainCover(root, generation: generation)
        #expect(state.projectedStack(root: root, input: input) == Array(navigation.path.dropFirst()))
        let exit = RootDetailPresentationState.Input(navigation: nil, navigationRevision: 2,
                                                      accountRevision: 1, isEligible: true)
        state.reconcile(exit, entryAnimation: nil, exitAnimation: nil, currentInput: { exit })
        #expect(!state.coverPresented)
        #expect(state.coverRoot == root)
        state.noteCoverDismissed(currentInput: exit)
        state.retainCover(root, generation: generation)
        #expect(state.coverRoot == nil)
    }

    @Test func coverReturnRejectsInvalidWritesAndClosesOnce() throws {
        let coordinator = AppCoordinator(playbackHookProvider: { nil })
        let state = RootDetailPresentationState()
        coordinator.navigate(to: .articleReader(99))
        func read() -> RootDetailPresentationState.Input {
            .init(navigation: coordinator.detailNavigation,
                  navigationRevision: coordinator.contentLinkNavigationRevision,
                  accountRevision: 1, isEligible: true)
        }
        let initial = read()
        let root = try #require(initial.navigation?.root)
        state.reconcile(initial, entryAnimation: nil, exitAnimation: nil, currentInput: read)
        let request = RootDetailPresentationState.PopRequest(generation: state.generation, input: initial)
        func send(_ action: RootDetailPresentationState.CoverReturn) -> Bool {
            state.handleReturn(action, request: request, coordinator: coordinator, currentInput: read)
        }
        #expect(!send(.presentation(true)))
        #expect(!send(.stack(root, [])))
        #expect(!send(.stack(root, [root])))
        #expect(read() == initial)
        #expect(state.generation == request.generation)
        #expect(state.isVisible && state.projectionHeld)
        #expect(send(.presentation(false)))
        #expect(coordinator.detailNavigation == nil)
        let committed = read()
        #expect(!send(.edge(root)))
        #expect(!send(.close(root)))
        #expect(read() == committed)
        #expect(state.projectionHeld)
        state.noteCoverDismissed(currentInput: committed)
        #expect(!state.isVisible)
    }

    @Test func nativeReturnRejectsReplacedRoutesAndAccounts() throws {
        let coordinator = AppCoordinator(playbackHookProvider: { nil })
        let state = RootDetailPresentationState()
        coordinator.navigate(to: .articleReader(99))
        func input(_ account: UInt64 = 1) -> RootDetailPresentationState.Input {
            .init(navigation: coordinator.detailNavigation,
                  navigationRevision: coordinator.contentLinkNavigationRevision,
                  accountRevision: account, isEligible: true)
        }
        let initial = input()
        let navigation = try #require(initial.navigation)
        state.reconcile(initial, entryAnimation: nil, exitAnimation: nil, currentInput: { initial })
        let old = RootDetailPresentationState.PopRequest(generation: state.generation, input: initial)
        #expect(!state.pop(old, to: [], current: input(2), coordinator: coordinator))
        coordinator.noteContentLinkNavigationChange()
        #expect(!state.pop(old, to: [], current: initial, coordinator: coordinator))
        #expect(!state.pop(old, to: [], current: input(), coordinator: coordinator))
        #expect(coordinator.detailNavigation == navigation)
        let current = RootDetailPresentationState.PopRequest(generation: state.generation, input: input())
        #expect(state.pop(current, to: [], current: input(), coordinator: coordinator))
        #expect(coordinator.detailNavigation == nil)
        #expect(!state.pop(current, to: [], current: input(), coordinator: coordinator))
    }

    @Test("Entry, same-root path update, and exit lifecycle")
    func entryUpdateAndExit() {
        let state = RootDetailPresentationState()
        let video1 = Route.videoDetail(.aid(1))
        let nav1 = makeDetailNavigation(routes: [video1])

        let enterInput = RootDetailPresentationState.Input(
            navigation: nav1,
            navigationRevision: 1,
            accountRevision: 0,
            isEligible: true
        )
        #expect(!state.isVisible)
        #expect(!state.projectionHeld)

        state.reconcile(enterInput, entryAnimation: nil, exitAnimation: nil, currentInput: { enterInput })
        #expect(state.isVisible)
        #expect(state.projectionHeld)
        #expect(state.navigation == nav1)
        #expect(state.generation == 1)
        #expect(state.hidesDetailInRootShell(for: enterInput))

        // Pushing another route onto the same root keeps generation stable.
        let nav2 = makeDetailNavigation(routes: [video1, .userSpace(99)])
        let pushInput = RootDetailPresentationState.Input(
            navigation: nav2,
            navigationRevision: 2,
            accountRevision: 0,
            isEligible: true
        )
        state.reconcile(pushInput, entryAnimation: nil, exitAnimation: nil, currentInput: { pushInput })
        #expect(state.isVisible)
        #expect(state.navigation == nav2)
        #expect(state.generation == 1)

        // Clearing navigation exits cleanly.
        let exitInput = RootDetailPresentationState.Input(
            navigation: nil,
            navigationRevision: 3,
            accountRevision: 0,
            isEligible: true
        )
        state.reconcile(exitInput, entryAnimation: nil, exitAnimation: nil, currentInput: { exitInput })
        #expect(!state.isVisible)
        #expect(!state.projectionHeld)
        #expect(state.navigation == nil)
        #expect(state.generation == 2)
        #expect(!state.hidesDetailInRootShell(for: exitInput))
    }

    @Test("Losing outer-host eligibility exits cleanly for compact split view")
    func compactSplitViewIneligibilityExits() {
        let state = RootDetailPresentationState()
        let nav = makeDetailNavigation(routes: [.videoDetail(.aid(10))])
        let regularInput = RootDetailPresentationState.Input(
            navigation: nav,
            navigationRevision: 1,
            accountRevision: 0,
            isEligible: true
        )
        state.reconcile(regularInput, entryAnimation: nil, exitAnimation: nil, currentInput: { regularInput })
        #expect(state.isVisible)
        #expect(state.projectionHeld)

        let compactInput = RootDetailPresentationState.Input(
            navigation: nil,
            navigationRevision: 2,
            accountRevision: 0,
            isEligible: false
        )
        state.reconcile(compactInput, entryAnimation: nil, exitAnimation: nil, currentInput: { compactInput })
        #expect(!state.isVisible)
        #expect(!state.projectionHeld)
        #expect(state.navigation == nil)
        #expect(!state.hidesDetailInRootShell(for: compactInput))
    }

    @Test("Native pop reconciliation suppresses stale path during dismissal")
    func nativePopReconciliation() {
        let state = RootDetailPresentationState()
        let video = Route.videoDetail(.aid(42))
        let nav = makeDetailNavigation(routes: [video, .userSpace(7)])
        let activeInput = RootDetailPresentationState.Input(
            navigation: nav,
            navigationRevision: 1,
            accountRevision: 0,
            isEligible: true
        )
        state.reconcile(activeInput, entryAnimation: nil, exitAnimation: nil, currentInput: { activeInput })
        let generation = state.generation

        // While visible and eligible, nativePath reflects current input path.
        #expect(state.nativePath(for: nav, generation: generation, input: activeInput) == nav.path)

        // Mismatched generation is ignored.
        let poppedInput = RootDetailPresentationState.Input(
            navigation: nil,
            navigationRevision: 2,
            accountRevision: 0,
            isEligible: true
        )
        state.noteCommittedNativePop(root: nav.root, generation: generation + 99, input: poppedInput)
        #expect(state.nativePath(for: nav, generation: generation, input: poppedInput) == nav.path)

        // Matching generation marks committed native pop and empties nativePath once outer host is no longer required.
        state.noteCommittedNativePop(root: nav.root, generation: generation, input: poppedInput)
        #expect(state.nativePath(for: nav, generation: generation, input: poppedInput).isEmpty)

        state.reconcile(poppedInput, entryAnimation: nil, exitAnimation: nil, currentInput: { poppedInput })
        #expect(!state.isVisible)
        #expect(!state.projectionHeld)
    }

    @Test("Account revision bump forces a new generation even for an identical root route")
    func accountRevisionHandling() {
        let state = RootDetailPresentationState()
        let nav = makeDetailNavigation(routes: [.videoDetail(.aid(77))])

        let rev1Input = RootDetailPresentationState.Input(
            navigation: nav,
            navigationRevision: 1,
            accountRevision: 1,
            isEligible: true
        )
        state.reconcile(rev1Input, entryAnimation: nil, exitAnimation: nil, currentInput: { rev1Input })
        #expect(state.generation == 1)
        #expect(state.accountRevision == 1)

        // Same root under a new account revision must increment generation and update accountRevision.
        let rev2Input = RootDetailPresentationState.Input(
            navigation: nav,
            navigationRevision: 2,
            accountRevision: 2,
            isEligible: true
        )
        state.reconcile(rev2Input, entryAnimation: nil, exitAnimation: nil, currentInput: { rev2Input })
        #expect(state.isVisible)
        #expect(state.generation == 2)
        #expect(state.accountRevision == 2)

        // Account switch clearing navigation exits completely.
        let rev3Cleared = RootDetailPresentationState.Input(
            navigation: nil,
            navigationRevision: 3,
            accountRevision: 3,
            isEligible: true
        )
        state.reconcile(rev3Cleared, entryAnimation: nil, exitAnimation: nil, currentInput: { rev3Cleared })
        #expect(!state.isVisible)
        #expect(!state.projectionHeld)
        #expect(state.navigation == nil)
    }
}
