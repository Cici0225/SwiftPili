import Observation
import SwiftUI

@MainActor
@Observable
final class RootDetailPresentationState {
    struct Input: Equatable {
        let navigation: DetailNavigation?
        let navigationRevision: UInt64
        let accountRevision: UInt64
        let isEligible: Bool
        var requiresOuterHost: Bool { isEligible && navigation != nil }
    }

    private(set) var navigation: DetailNavigation?
    private var mountedRoot: DetailRouteOccurrence?
    // Unlike the path generation, this survives root replacement and the exit animation.
    private(set) var coverCycle: UInt64 = 0
    private(set) var coverLinks: ContentLinkLifetime?
    var coverRoot: DetailRouteOccurrence? { navigation?.root ?? mountedRoot }
    var coverPresented: Bool { isVisible && navigation != nil }

    func retainCover(_ root: DetailRouteOccurrence, generation: Int) {
        guard self.generation == generation, navigation?.root == root else { return }
        mountedRoot = root
    }

    func projectedStack(root: DetailRouteOccurrence, input: Input) -> [DetailRouteOccurrence] {
        guard let navigation, navigation.root == root else { return [] }
        return Array(nativePath(for: navigation, generation: generation, input: input).dropFirst())
    }
    private(set) var accountRevision: UInt64 = 0
    private(set) var isVisible = false
    private(set) var projectionHeld = false
    private(set) var usesDetailCover: Bool?
    private(set) var shellRevision: UInt64 = 0

    func retireShellBindings() {
        shellRevision &+= 1
    }
    private(set) var generation = 0
    @ObservationIgnored private var committedNativePopGeneration: Int?
    @ObservationIgnored private weak var coordinator: AppCoordinator?
    @ObservationIgnored private var observationRevision: UInt64 = 0
    @ObservationIgnored private var observedAccount: UInt64?

    func bind(_ coordinator: AppCoordinator, account: UInt64, eligible: Bool) {
        observationRevision &+= 1
        usesDetailCover = eligible
        self.coordinator = coordinator
        observedAccount = account
        if eligible {
            observeNavigation()
        } else {
            let input = Input(navigation: nil, navigationRevision: 0, accountRevision: account, isEligible: false)
            reconcile(input, entryAnimation: nil, exitAnimation: nil, currentInput: { input })
        }
    }

    func detach() {
        retireCoverLinks()
        retireShellBindings()
        observationRevision &+= 1
        usesDetailCover = nil
        observedAccount = nil
        coverCycle &+= 1
        mountedRoot = nil
        coordinator = nil
        generation += 1
        committedNativePopGeneration = nil
        navigation = nil
        isVisible = false
        projectionHeld = false
    }

    private func observeNavigation() {
        guard let coordinator, let account = observedAccount else { return }
        let revision = observationRevision
        let read = { [weak coordinator] in
            Input(navigation: coordinator?.detailNavigation,
                  navigationRevision: coordinator?.contentLinkNavigationRevision ?? 0,
                  accountRevision: account, isEligible: true)
        }
        let input = withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.observationRevision == revision else { return }
                self.observeNavigation()
            }
        }
        let motion = AppMotionPreferences.current
        reconcile(input,
                  entryAnimation: motion.feedbackAnimation(normal: AppTransitionMotion.detailEntryAnimation),
                  exitAnimation: motion.feedbackAnimation(normal: AppTransitionMotion.detailExitAnimation),
                  currentInput: read)
    }

    /// Capture the route before UIKit starts an interaction. A later push/pop can
    /// return to an identical path without changing the cover generation.
    struct PopRequest {
        let generation: Int
        let input: Input
    }

    enum CoverReturn {
        case close(DetailRouteOccurrence)
        case edge(DetailRouteOccurrence)
        case presentation(Bool)
        case stack(DetailRouteOccurrence, [DetailRouteOccurrence])
    }

    func isAtRoot(_ root: DetailRouteOccurrence, input: Input) -> Bool {
        guard isVisible, let navigation, navigation.root == root else { return false }
        return nativePath(for: navigation, generation: generation, input: input) == [root]
    }

    @discardableResult
    func handleReturn(_ action: CoverReturn, request: PopRequest, coordinator: AppCoordinator,
                      currentInput: @escaping () -> Input) -> Bool {
        guard let requested = request.input.navigation else { return false }
        let current = currentInput()
        let root = requested.root
        switch action {
        case .stack(let origin, let pushed):
            guard origin == root else { return false }
            return pop(request, to: [root] + pushed, current: current, coordinator: coordinator)
        case .close(let origin):
            guard origin == root, root.route.requiresCoverCloseButton,
                  isAtRoot(root, input: current) else { return false }
        case .edge(let origin):
            guard origin == root, isAtRoot(root, input: current) else { return false }
        case .presentation(let presented):
            guard !presented else { return false }
        }
        guard pop(request, to: [], current: current, coordinator: coordinator) else { return false }
        switch action {
        case .edge:
            markEdgePopCompleted(root: root, generation: request.generation)
            reconcile(currentInput(), entryAnimation: nil, exitAnimation: nil, currentInput: currentInput)
        case .presentation:
            noteCommittedNativePop(root: root, generation: request.generation, input: currentInput())
        case .close, .stack:
            break
        }
        return true
    }

    @discardableResult
    func pop(_ request: PopRequest, to path: [DetailRouteOccurrence], current: Input,
             coordinator: AppCoordinator) -> Bool {
        guard isVisible, projectionHeld, request.generation == generation, request.input == current,
              current.requiresOuterHost, current.accountRevision == accountRevision,
              let navigation, navigation == current.navigation,
              coordinator.contentLinkNavigationRevision == current.navigationRevision else { return false }
        return coordinator.popDetailNavigation(to: path, from: navigation)
    }

    func hidesDetailInRootShell(for input: Input) -> Bool {
        input.requiresOuterHost || projectionHeld
    }

    func reconcile(
        _ input: Input,
        entryAnimation: Animation?,
        exitAnimation: Animation?,
        currentInput: @escaping () -> Input
    ) {
        guard input.requiresOuterHost, let navigation = input.navigation else {
            beginExit(animation: exitAnimation, currentInput: currentInput)
            return
        }

        if isVisible, self.navigation?.root == navigation.root, accountRevision == input.accountRevision {
            committedNativePopGeneration = nil
            if self.navigation != navigation { self.navigation = navigation }
            return
        }

        committedNativePopGeneration = nil
        generation += 1
        accountRevision = input.accountRevision
        projectionHeld = true
        if isVisible {
            withTransaction(Transaction(animation: nil)) {
                self.navigation = navigation
            }
            return
        }

        retireCoverLinks()
        coverLinks = ContentLinkLifetime()
        self.navigation = navigation
        coverCycle &+= 1
        Self.animate(entryAnimation, changes: { self.isVisible = true }, completion: {})
    }

    func nativePath(
        for navigation: DetailNavigation, generation: Int, input: Input
    ) -> [DetailRouteOccurrence] {
        guard isVisible else { return [] }
        if self.generation == generation, committedNativePopGeneration == generation,
           self.navigation?.root == navigation.root, !input.requiresOuterHost {
            return []
        }
        if isVisible, projectionHeld, self.generation == generation,
           self.navigation?.root == navigation.root,
           accountRevision == input.accountRevision, input.requiresOuterHost,
           let currentNavigation = input.navigation, currentNavigation.root == navigation.root {
            return currentNavigation.path
        }
        return navigation.path
    }

    func noteCommittedNativePop(
        root: DetailRouteOccurrence, generation: Int, input: Input
    ) {
        guard isVisible, projectionHeld, self.generation == generation,
              navigation?.root == root else { return }
        committedNativePopGeneration = generation
    }

    func markEdgePopCompleted(
        root: DetailRouteOccurrence,
        generation: Int
    ) {
        guard isVisible, projectionHeld, self.generation == generation,
              navigation?.root == root else { return }
        committedNativePopGeneration = generation
    }

    private func retireCoverLinks() {
        guard let links = coverLinks else { return }
        coverLinks = nil
        links.deactivate()
        if coordinator?.activeCoverLinkContext?.presentationID == links.id {
            coordinator?.activeCoverLinkContext = nil
        }
        coordinator?.contentLinks.cancel(lifetimeID: links.id)
    }

    func noteCoverDismissed(currentInput: Input, cycle: UInt64? = nil) {
        guard cycle == nil || cycle == coverCycle else { return }
        if !isVisible || navigation == nil {
            mountedRoot = nil
            retireCoverLinks()
        }
        guard projectionHeld, !currentInput.requiresOuterHost else { return }
        if isVisible {
            guard committedNativePopGeneration == generation else { return }
            mountedRoot = nil
            retireCoverLinks()
            beginExit(animation: nil, currentInput: { currentInput })
            return
        }
        navigation = nil
        projectionHeld = false
    }

    private func beginExit(animation: Animation?, currentInput: @escaping () -> Input) {
        guard projectionHeld, isVisible else { return }
        let exitAnimation = committedNativePopGeneration == generation ? nil : animation
        committedNativePopGeneration = nil
        generation += 1
        let exitGeneration = generation
        Self.animate(exitAnimation, changes: { self.isVisible = false }, completion: {
            guard exitGeneration == self.generation,
                  !self.isVisible,
                  !currentInput().requiresOuterHost
            else { return }
            self.retireCoverLinks()
            self.navigation = nil
            self.projectionHeld = false
        })
    }

    private static func animate(_ animation: Animation?, changes: () -> Void, completion: @escaping () -> Void) {
        if let animation {
            withAnimation(animation, completionCriteria: .logicallyComplete, changes, completion: completion)
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction, changes)
            completion()
        }
    }
}
