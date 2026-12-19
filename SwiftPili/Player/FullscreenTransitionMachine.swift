import Foundation
import UIKit

/// Pure-value state machine governing the fullscreen presentation host lifecycle.
///
/// Replaces the coordinator's parallel boolean flags (`presentInFlight`,
/// `dismissalInFlight`, `activeAnimationPhase`, `awaitingEnterAttachment`,
/// `enterAttachmentCommitScheduled`, `awaitingInlineReattach`,
/// `inlineReattachCommitScheduled`, `pendingInlineDismissSource`, etc.) with a
/// single mutually-exclusive `Phase` sum type and deterministic `Effect` list.
struct FullscreenTransitionMachine: Sendable {
    struct OrientationRequest: Equatable, Sendable {
        let mask: UIInterfaceOrientationMask
        let label: String
    }

    enum Phase: Equatable, Sendable {
        case inline
        case reserved(hostID: UUID)
        case presenting(hostID: UUID, leaveRequested: Bool)
        case awaitingFullscreenSurface(hostID: UUID, waitGeneration: UInt64, commitScheduled: Bool)
        case enteringReady(hostID: UUID)
        case animatingEnter(hostID: UUID, drivenByRotation: Bool)
        case fullscreen(hostID: UUID)
        case leavingReady(hostID: UUID)
        case animatingLeave(hostID: UUID, drivenByRotation: Bool)
        case awaitingInlineSurface(hostID: UUID, waitGeneration: UInt64, commitScheduled: Bool, source: String)
        case dismissing(hostID: UUID)
        case retired(outgoingHostID: UUID?, dismissing: Bool)
    }

    enum RotationMode: Equatable, Sendable {
        case steady
        case entering
        case leaving
    }

    struct RotationDecision: Equatable, Sendable {
        let generation: UInt64
        let mode: RotationMode
    }

    struct Environment {
        var supportsOrientationLock: Bool
        var wantsFullscreen: Bool
        var isPortraitContent: Bool
        var hostIsPresented: Bool
        var hasUsableFullscreenSurface: Bool
        var hasUsableInlineSurface: Bool
        var hasTransitionCover: Bool
        var sceneWillRotate: (UIInterfaceOrientationMask) -> Bool

        init(
            supportsOrientationLock: Bool = false,
            wantsFullscreen: Bool = false,
            isPortraitContent: Bool = false,
            hostIsPresented: Bool = false,
            hasUsableFullscreenSurface: Bool = false,
            hasUsableInlineSurface: Bool = false,
            hasTransitionCover: Bool = false,
            sceneWillRotate: @escaping (UIInterfaceOrientationMask) -> Bool = { _ in false }
        ) {
            self.supportsOrientationLock = supportsOrientationLock
            self.wantsFullscreen = wantsFullscreen
            self.isPortraitContent = isPortraitContent
            self.hostIsPresented = hostIsPresented
            self.hasUsableFullscreenSurface = hasUsableFullscreenSurface
            self.hasUsableInlineSurface = hasUsableInlineSurface
            self.hasTransitionCover = hasTransitionCover
            self.sceneWillRotate = sceneWillRotate
        }
    }

    enum Effect: Equatable, Sendable {
        case cancelHandoffWaitTasks
        case cancelRotationFallback
        case cancelHostActiveTransition(hostID: UUID)
        case installTransitionCoverIfNeeded(hostID: UUID)
        case clearTransitionCover(hostID: UUID)
        case scheduleClearTransitionCover(hostID: UUID, generation: UInt64)
        case syncTransitionState(hostID: UUID, phase: PlayerFullscreenTransitionState.Phase)
        case clearTransitionState(hostID: UUID?)
        case presentReservedHost(hostID: UUID)
        case startEnterSurfaceTimeout(hostID: UUID, generation: UInt64)
        case scheduleEnterSurfaceReadyCommit(hostID: UUID, generation: UInt64, reason: String)
        case beginEnterAnimation(hostID: UUID)
        case beginLeaveAnimation(hostID: UUID)
        case completeLeaveAndDismiss(hostID: UUID, source: String)
        case startInlineReattachTimeout(hostID: UUID, generation: UInt64, source: String)
        case scheduleInlineReattachDismissal(hostID: UUID, generation: UInt64, source: String)
        case dismissHost(hostID: UUID, animated: Bool)
        case finalizeHostDismissal(hostID: UUID, source: String, clearSessionState: Bool)
        case cancelUnpresentedReservedHost(hostID: UUID)
        case applySceneOrientation(OrientationRequest, generation: UInt64, willRotate: Bool, reason: String)
        case activateFullscreenKeyboard
        case relinquishCleanup(outgoingHostID: UUID?, dismissHost: Bool)
        case reconcile
        case log(event: String, detail: String?)
    }

    private(set) var phase: Phase = .inline
    private(set) var pendingOrientation: OrientationRequest?
    private(set) var rotationGeneration: UInt64 = 0
    private(set) var rotationInFlight = false
    private(set) var handoffWaitGeneration: UInt64 = 0

    // MARK: - Derived Properties

    var activeHostID: UUID? {
        switch phase {
        case .inline:
            return nil
        case .reserved(let id),
             .presenting(let id, _),
             .awaitingFullscreenSurface(let id, _, _),
             .enteringReady(let id),
             .animatingEnter(let id, _),
             .fullscreen(let id),
             .leavingReady(let id),
             .animatingLeave(let id, _),
             .awaitingInlineSurface(let id, _, _, _),
             .dismissing(let id):
            return id
        case .retired(let outgoingHostID, _):
            return outgoingHostID
        }
    }

    var transitionStatePhase: PlayerFullscreenTransitionState.Phase {
        switch phase {
        case .inline, .retired:
            return .idle
        case .reserved,
             .presenting(_, leaveRequested: false),
             .awaitingFullscreenSurface,
             .enteringReady,
             .animatingEnter:
            return .entering
        case .fullscreen:
            return .fullscreen
        case .presenting(_, leaveRequested: true),
             .leavingReady,
             .animatingLeave,
             .awaitingInlineSurface,
             .dismissing:
            return .leaving
        }
    }

    var isEntering: Bool {
        transitionStatePhase == .entering
    }

    var isFullscreen: Bool {
        if case .fullscreen = phase { return true }
        return false
    }

    var isLeaving: Bool {
        transitionStatePhase == .leaving
    }

    var isRetired: Bool {
        if case .retired = phase { return true }
        return false
    }

    var isReserved: Bool {
        if case .reserved = phase { return true }
        return false
    }

    var isPresentInFlight: Bool {
        if case .presenting = phase { return true }
        return false
    }

    var isDismissalInFlight: Bool {
        switch phase {
        case .dismissing, .retired(_, dismissing: true):
            return true
        default:
            return false
        }
    }

    var isAwaitingEnterSurface: Bool {
        if case .awaitingFullscreenSurface = phase { return true }
        return false
    }

    var isAwaitingInlineSurface: Bool {
        if case .awaitingInlineSurface = phase { return true }
        return false
    }

    func acceptsRotationPinning(hostID: UUID, generation: UInt64) -> Bool {
        activeHostID == hostID && generation != 0 && generation == rotationGeneration
    }

    // MARK: - Reset

    mutating func resetForHostKeyChange() -> [Effect] {
        handoffWaitGeneration &+= 1
        phase = .inline
        pendingOrientation = nil
        rotationInFlight = false
        return [.cancelHandoffWaitTasks, .cancelRotationFallback]
    }

    // MARK: - Reservation & Presentation

    mutating func reserveNewHost(hostID: UUID) -> [Effect] {
        guard phase == .inline else { return [] }
        // A host can resize before any orientation request. Zero is reserved
        // for transitions that must not take over the entry animation.
        rotationGeneration &+= 1
        phase = .reserved(hostID: hostID)
        return [.syncTransitionState(hostID: hostID, phase: .entering)]
    }

    mutating func reenterLeavingHost(
        hostID: UUID,
        hasTransitionCoverToInstall: Bool,
        env: Environment
    ) -> [Effect] {
        guard activeHostID == hostID,
              !isDismissalInFlight,
              env.hostIsPresented else { return [] }
        let wasAwaitingInline: Bool
        switch phase {
        case .leavingReady, .animatingLeave:
            wasAwaitingInline = false
        case .awaitingInlineSurface:
            wasAwaitingInline = true
        default:
            return []
        }

        var effects: [Effect] = []
        handoffWaitGeneration &+= 1
        effects.append(.cancelHandoffWaitTasks)
        rotationGeneration &+= 1
        effects.append(.cancelRotationFallback)
        effects.append(.cancelHostActiveTransition(hostID: hostID))
        effects.append(.syncTransitionState(hostID: hostID, phase: .entering))

        if wasAwaitingInline || !env.hasUsableFullscreenSurface {
            if hasTransitionCoverToInstall && !env.hasTransitionCover {
                effects.append(.installTransitionCoverIfNeeded(hostID: hostID))
            }
            var nextEnv = env
            nextEnv.hasTransitionCover = env.hasTransitionCover || hasTransitionCoverToInstall
            effects.append(contentsOf: enterSurfaceReadinessWait(hostID: hostID, env: nextEnv))
        } else {
            phase = .enteringReady(hostID: hostID)
            effects.append(.clearTransitionCover(hostID: hostID))
        }
        return effects
    }

    mutating func cancelReservedHost(hostID: UUID, hostIsPresented: Bool) -> [Effect] {
        guard activeHostID == hostID, isEntering else { return [] }
        var effects: [Effect] = []
        handoffWaitGeneration &+= 1
        effects.append(.cancelHandoffWaitTasks)

        if hostIsPresented {
            if case .awaitingFullscreenSurface = phase {
                phase = .enteringReady(hostID: hostID)
            }
            effects.append(.reconcile)
            return effects
        }

        effects.append(.cancelRotationFallback)
        pendingOrientation = nil
        rotationInFlight = false
        phase = .inline
        effects.append(.cancelUnpresentedReservedHost(hostID: hostID))
        effects.append(.clearTransitionState(hostID: hostID))
        return effects
    }

    mutating func beginPresent(hostID: UUID) -> [Effect] {
        guard phase == .reserved(hostID: hostID) else { return [] }
        phase = .presenting(hostID: hostID, leaveRequested: false)
        return [.log(event: "presentRequested", detail: "style:overFullScreen")]
    }

    mutating func presentCompleted(hostID: UUID, env: Environment) -> [Effect] {
        guard case .presenting(let presentingID, _) = phase, presentingID == hostID else { return [] }
        if !env.hostIsPresented {
            phase = .leavingReady(hostID: hostID)
            return [.completeLeaveAndDismiss(hostID: hostID, source: "presentationRefused")]
        }
        var effects: [Effect] = []
        if !env.wantsFullscreen {
            handoffWaitGeneration &+= 1
            effects.append(.cancelHandoffWaitTasks)
            phase = .leavingReady(hostID: hostID)
            effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            effects.append(.log(event: "hostPresented", detail: nil))
            effects.append(contentsOf: commitPendingOrientation(reason: "presented", env: env))
            effects.append(.reconcile)
            return effects
        }
        effects.append(.log(event: "hostPresented", detail: nil))
        effects.append(contentsOf: enterSurfaceReadinessWait(hostID: hostID, env: env))
        return effects
    }

    // MARK: - Reconcile

    mutating func reconcile(env: Environment) -> [Effect] {
        guard let hostID = activeHostID else { return [] }
        if env.wantsFullscreen {
            switch phase {
            case .reserved:
                return [.presentReservedHost(hostID: hostID)]
            case .enteringReady where !rotationInFlight && pendingOrientation == nil:
                phase = .animatingEnter(hostID: hostID, drivenByRotation: false)
                return [.beginEnterAnimation(hostID: hostID)]
            default:
                return []
            }
        }

        var effects: [Effect] = []
        switch phase {
        case .inline, .retired:
            return []
        case .presenting(_, leaveRequested: false):
            handoffWaitGeneration &+= 1
            rotationGeneration &+= 1
            phase = .presenting(hostID: hostID, leaveRequested: true)
            effects.append(.cancelHandoffWaitTasks)
            effects.append(.cancelHostActiveTransition(hostID: hostID))
            effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            return effects
        case .presenting(_, leaveRequested: true):
            return []
        case .reserved, .awaitingFullscreenSurface, .enteringReady, .animatingEnter, .fullscreen:
            handoffWaitGeneration &+= 1
            rotationGeneration &+= 1
            phase = .leavingReady(hostID: hostID)
            effects.append(.cancelHandoffWaitTasks)
            effects.append(.cancelHostActiveTransition(hostID: hostID))
            effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
        case .leavingReady, .animatingLeave, .awaitingInlineSurface, .dismissing:
            break
        }

        if case .leavingReady = phase,
           !rotationInFlight,
           pendingOrientation == nil {
            if !env.hostIsPresented {
                effects.append(.completeLeaveAndDismiss(hostID: hostID, source: "unsubmitted"))
            } else {
                phase = .animatingLeave(hostID: hostID, drivenByRotation: false)
                effects.append(.beginLeaveAnimation(hostID: hostID))
            }
        }
        return effects
    }

    // MARK: - Orientation

    mutating func applyOrientation(
        mask: UIInterfaceOrientationMask,
        label: String,
        env: Environment
    ) -> [Effect] {
        guard env.supportsOrientationLock else {
            pendingOrientation = nil
            rotationInFlight = false
            return []
        }

        pendingOrientation = OrientationRequest(mask: mask, label: label)
        var effects: [Effect] = []

        if !env.wantsFullscreen, let hostID = activeHostID {
            switch phase {
            case .presenting(_, leaveRequested: false):
                handoffWaitGeneration &+= 1
                rotationGeneration &+= 1
                phase = .presenting(hostID: hostID, leaveRequested: true)
                effects.append(.cancelHandoffWaitTasks)
                effects.append(.cancelHostActiveTransition(hostID: hostID))
                effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            case .reserved, .awaitingFullscreenSurface, .enteringReady, .animatingEnter, .fullscreen:
                handoffWaitGeneration &+= 1
                rotationGeneration &+= 1
                phase = .leavingReady(hostID: hostID)
                effects.append(.cancelHandoffWaitTasks)
                effects.append(.cancelHostActiveTransition(hostID: hostID))
                effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            default:
                break
            }
        }

        let canCommitHostPresented: Bool
        switch phase {
        case .enteringReady, .animatingEnter, .fullscreen,
             .leavingReady, .animatingLeave, .awaitingInlineSurface, .dismissing:
            canCommitHostPresented = true
        case .inline, .reserved, .presenting, .awaitingFullscreenSurface, .retired:
            canCommitHostPresented = false
        }

        if canCommitHostPresented {
            effects.append(contentsOf: commitPendingOrientation(reason: "hostPresented", env: env))
        } else if !env.wantsFullscreen {
            effects.append(contentsOf: commitPendingOrientation(reason: "entryCancelled", env: env))
        }
        return effects
    }

    mutating func commitPendingOrientation(reason: String, env: Environment) -> [Effect] {
        guard let request = pendingOrientation else { return [] }
        pendingOrientation = nil
        var effects: [Effect] = [.cancelRotationFallback]

        guard env.supportsOrientationLock else {
            rotationInFlight = false
            return effects
        }

        rotationGeneration &+= 1
        let generation = rotationGeneration
        let willRotate = env.sceneWillRotate(request.mask)
        rotationInFlight = willRotate
        effects.append(.applySceneOrientation(request, generation: generation, willRotate: willRotate, reason: reason))
        return effects
    }

    mutating func rotationRejected(hostID: UUID, generation: UInt64) -> [Effect] {
        guard activeHostID == hostID, rotationGeneration == generation else { return [] }
        rotationInFlight = false
        return [.cancelRotationFallback, .reconcile]
    }

    mutating func rotationFallbackTimedOut(hostID: UUID, generation: UInt64) -> [Effect] {
        guard activeHostID == hostID, rotationInFlight, rotationGeneration == generation else { return [] }
        rotationInFlight = false
        return [.reconcile]
    }

    // MARK: - Surface Handoff

    private mutating func enterSurfaceReadinessWait(
        hostID: UUID,
        env: Environment
    ) -> [Effect] {
        handoffWaitGeneration &+= 1
        let waitGen = handoffWaitGeneration
        var effects: [Effect] = [.cancelHandoffWaitTasks]

        if env.hasUsableFullscreenSurface {
            if env.hasTransitionCover {
                phase = .awaitingFullscreenSurface(hostID: hostID, waitGeneration: waitGen, commitScheduled: true)
                effects.append(.scheduleEnterSurfaceReadyCommit(hostID: hostID, generation: waitGen, reason: "alreadyUsable"))
            } else {
                phase = .awaitingFullscreenSurface(hostID: hostID, waitGeneration: waitGen, commitScheduled: true)
                effects.append(contentsOf: finishEnterSurfaceReadiness(
                    hostID: hostID,
                    generation: waitGen,
                    reason: "alreadyUsable",
                    env: env
                ))
            }
            return effects
        }

        phase = .awaitingFullscreenSurface(hostID: hostID, waitGeneration: waitGen, commitScheduled: false)
        effects.append(.startEnterSurfaceTimeout(hostID: hostID, generation: waitGen))
        return effects
    }

    mutating func surfaceAttachmentChanged(hostID: UUID, env: Environment) -> [Effect] {
        guard activeHostID == hostID else { return [] }
        switch phase {
        case .awaitingFullscreenSurface(let id, let waitGen, let commitScheduled):
            guard env.hasUsableFullscreenSurface, !commitScheduled else { return [] }
            phase = .awaitingFullscreenSurface(hostID: id, waitGeneration: waitGen, commitScheduled: true)
            return [.scheduleEnterSurfaceReadyCommit(hostID: id, generation: waitGen, reason: "surfaceAttached")]

        case .awaitingInlineSurface(let id, let waitGen, let commitScheduled, let source):
            guard env.hasUsableInlineSurface, !commitScheduled else { return [] }
            phase = .awaitingInlineSurface(hostID: id, waitGeneration: waitGen, commitScheduled: true, source: source)
            return [.scheduleInlineReattachDismissal(hostID: id, generation: waitGen, source: source)]

        case .reserved, .presenting(_, leaveRequested: false), .enteringReady, .animatingEnter, .fullscreen:
            guard env.hasTransitionCover, env.hasUsableFullscreenSurface else { return [] }
            return [.scheduleClearTransitionCover(hostID: hostID, generation: handoffWaitGeneration)]

        default:
            return []
        }
    }

    mutating func finishEnterSurfaceReadiness(
        hostID: UUID,
        generation: UInt64,
        reason: String,
        env: Environment
    ) -> [Effect] {
        guard case .awaitingFullscreenSurface(let id, let waitGen, _) = phase,
              id == hostID,
              waitGen == generation else { return [] }

        var effects: [Effect] = []
        handoffWaitGeneration &+= 1
        effects.append(.cancelHandoffWaitTasks)
        if env.hasUsableFullscreenSurface {
            effects.append(.clearTransitionCover(hostID: hostID))
        }
        guard env.wantsFullscreen else {
            phase = .leavingReady(hostID: hostID)
            effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            effects.append(.reconcile)
            return effects
        }
        phase = .enteringReady(hostID: hostID)
        effects.append(.log(event: "enterSurfaceReady", detail: reason))
        effects.append(contentsOf: commitPendingOrientation(reason: "enterSurfaceReady", env: env))
        effects.append(.reconcile)
        return effects
    }

    mutating func beginInlineReattachWait(
        hostID: UUID,
        source: String,
        env: Environment
    ) -> [Effect] {
        guard activeHostID == hostID, !isDismissalInFlight, !isAwaitingInlineSurface else { return [] }
        handoffWaitGeneration &+= 1
        let waitGen = handoffWaitGeneration
        var effects: [Effect] = [.cancelHandoffWaitTasks]

        if env.hasUsableInlineSurface {
            phase = .awaitingInlineSurface(hostID: hostID, waitGeneration: waitGen, commitScheduled: true, source: source)
            effects.append(.scheduleInlineReattachDismissal(hostID: hostID, generation: waitGen, source: source))
            return effects
        }

        phase = .awaitingInlineSurface(hostID: hostID, waitGeneration: waitGen, commitScheduled: false, source: source)
        effects.append(.startInlineReattachTimeout(hostID: hostID, generation: waitGen, source: source))
        return effects
    }

    mutating func finishInlineReattach(
        hostID: UUID,
        generation: UInt64,
        source: String,
        env: Environment
    ) -> [Effect] {
        guard case .awaitingInlineSurface(let id, let waitGen, _, _) = phase,
              id == hostID,
              waitGen == generation else { return [] }

        var effects: [Effect] = []
        handoffWaitGeneration &+= 1
        effects.append(.cancelHandoffWaitTasks)

        guard !env.wantsFullscreen else {
            phase = .enteringReady(hostID: hostID)
            effects.append(.syncTransitionState(hostID: hostID, phase: .entering))
            effects.append(.reconcile)
            return effects
        }

        phase = .leavingReady(hostID: hostID)
        if !env.hostIsPresented {
            effects.append(contentsOf: hostDidDismiss(hostID: hostID, isCurrentCoordinator: true, source: source))
        } else {
            effects.append(contentsOf: beginDismissal(hostID: hostID))
        }
        return effects
    }

    // MARK: - Enter / Leave Animations

    mutating func enterAnimationCompleted(
        hostID: UUID,
        completed: Bool,
        wantsFullscreen: Bool
    ) -> [Effect] {
        guard activeHostID == hostID else { return [] }
        let wasAnimatingEnter: Bool
        if case .animatingEnter = phase {
            wasAnimatingEnter = true
        } else {
            wasAnimatingEnter = false
        }
        if completed, wasAnimatingEnter, wantsFullscreen {
            phase = .fullscreen(hostID: hostID)
            return [
                .syncTransitionState(hostID: hostID, phase: .fullscreen),
                .activateFullscreenKeyboard,
                .log(event: "enterSettled", detail: nil),
            ]
        }
        if wasAnimatingEnter {
            phase = .enteringReady(hostID: hostID)
        }
        return [.reconcile]
    }

    mutating func leaveAnimationCompleted(
        hostID: UUID,
        completed: Bool,
        wantsFullscreen: Bool
    ) -> [Effect] {
        guard activeHostID == hostID else { return [] }
        let wasAnimatingLeave: Bool
        if case .animatingLeave = phase {
            wasAnimatingLeave = true
            phase = .leavingReady(hostID: hostID)
        } else {
            wasAnimatingLeave = false
        }
        if completed, wasAnimatingLeave, !wantsFullscreen {
            return [.completeLeaveAndDismiss(hostID: hostID, source: "leaveAnimation")]
        }
        return [.reconcile]
    }

    // MARK: - Rotation Lifecycle

    mutating func hostRotationWillBegin(
        hostID: UUID,
        isLandscapeSize: Bool,
        env: Environment
    ) -> (decision: RotationDecision, effects: [Effect]) {
        guard activeHostID == hostID else {
            return (.init(generation: 0, mode: .steady), [])
        }
        let isPhone = env.supportsOrientationLock

        if !env.wantsFullscreen {
            if isAwaitingInlineSurface {
                return (.init(generation: 0, mode: .steady), [])
            }
            if isPhone, isLandscapeSize {
                return (.init(generation: 0, mode: .steady), [])
            }
            var effects: [Effect] = []
            if isAwaitingEnterSurface {
                handoffWaitGeneration &+= 1
                effects.append(.cancelHandoffWaitTasks)
            }
            effects.append(.cancelRotationFallback)
            phase = .animatingLeave(hostID: hostID, drivenByRotation: true)
            effects.append(.syncTransitionState(hostID: hostID, phase: .leaving))
            return (.init(generation: rotationGeneration, mode: .leaving), effects)
        }

        if isEntering {
            if isPhone, !env.isPortraitContent, !isLandscapeSize {
                return (.init(generation: 0, mode: .steady), [])
            }
            var effects: [Effect] = []
            if isAwaitingEnterSurface {
                handoffWaitGeneration &+= 1
                effects.append(.cancelHandoffWaitTasks)
                if env.hasUsableFullscreenSurface {
                    effects.append(.clearTransitionCover(hostID: hostID))
                }
            }
            effects.append(.cancelRotationFallback)
            phase = .animatingEnter(hostID: hostID, drivenByRotation: true)
            return (.init(generation: rotationGeneration, mode: .entering), effects)
        }

        return (.init(generation: rotationGeneration, mode: .steady), [.cancelRotationFallback])
    }

    mutating func hostDidCompleteRotation(
        hostID: UUID,
        completedMode: RotationMode,
        generation: UInt64,
        cancelled: Bool,
        env: Environment
    ) -> [Effect] {
        guard activeHostID == hostID else { return [] }
        var effects: [Effect] = []
        let isCurrentRotation = generation != 0 && generation == rotationGeneration
        if isCurrentRotation {
            effects.append(.cancelRotationFallback)
            rotationInFlight = false
            switch (completedMode, phase) {
            case (.entering, .animatingEnter):
                phase = .enteringReady(hostID: hostID)
            case (.leaving, .animatingLeave):
                phase = .leavingReady(hostID: hostID)
            default:
                break
            }
        }

        if pendingOrientation != nil {
            effects.append(contentsOf: commitPendingOrientation(reason: "rotationCompleted", env: env))
        }

        if env.wantsFullscreen {
            if env.supportsOrientationLock,
               !env.isPortraitContent,
               env.sceneWillRotate(.landscape) {
                if !rotationInFlight {
                    pendingOrientation = OrientationRequest(mask: .landscape, label: "landscape")
                    effects.append(contentsOf: commitPendingOrientation(reason: "reenterToLandscape", env: env))
                }
                return effects
            }
            if isCurrentRotation, !cancelled, completedMode == .entering,
               !rotationInFlight,
               phase == .enteringReady(hostID: hostID) {
                phase = .fullscreen(hostID: hostID)
                effects.append(.syncTransitionState(hostID: hostID, phase: .fullscreen))
                effects.append(.activateFullscreenKeyboard)
                effects.append(.log(event: "enterRotationSettled", detail: nil))
                return effects
            }
            if !rotationInFlight {
                effects.append(.reconcile)
            }
            return effects
        }

        if isLeaving {
            if env.supportsOrientationLock, env.sceneWillRotate(.portrait) {
                if !rotationInFlight {
                    pendingOrientation = OrientationRequest(mask: .portrait, label: "portrait")
                    effects.append(contentsOf: commitPendingOrientation(reason: "reverseToPortrait", env: env))
                }
                return effects
            }
            if isCurrentRotation, !cancelled, completedMode == .leaving,
               !rotationInFlight, pendingOrientation == nil,
               phase == .leavingReady(hostID: hostID) {
                effects.append(.completeLeaveAndDismiss(hostID: hostID, source: "rotationCompletion"))
                return effects
            }
        }

        if !rotationInFlight {
            effects.append(.reconcile)
        }
        return effects
    }

    // MARK: - Dismissal & Teardown

    mutating func beginDismissal(hostID: UUID) -> [Effect] {
        guard activeHostID == hostID, !isDismissalInFlight else { return [] }
        switch phase {
        case .retired(let outgoing, dismissing: false) where outgoing == hostID:
            phase = .retired(outgoingHostID: hostID, dismissing: true)
        default:
            handoffWaitGeneration &+= 1
            phase = .dismissing(hostID: hostID)
        }
        return [.cancelHandoffWaitTasks, .dismissHost(hostID: hostID, animated: false)]
    }

    mutating func hostDidDismiss(
        hostID: UUID,
        isCurrentCoordinator: Bool,
        source: String
    ) -> [Effect] {
        guard activeHostID == hostID else { return [] }
        handoffWaitGeneration &+= 1
        rotationInFlight = false

        let clearSessionState = isCurrentCoordinator && !isRetired
        if isRetired {
            phase = .retired(outgoingHostID: nil, dismissing: false)
        } else if isCurrentCoordinator {
            phase = .inline
            pendingOrientation = nil
        } else {
            phase = .inline
        }

        return [
            .cancelHandoffWaitTasks,
            .cancelRotationFallback,
            .clearTransitionCover(hostID: hostID),
            .clearTransitionState(hostID: hostID),
            .finalizeHostDismissal(hostID: hostID, source: source, clearSessionState: clearSessionState),
            .log(event: "hostDismissed", detail: source),
        ]
    }

    mutating func relinquishForOwnerReplacement(hostIsPresented: Bool) -> [Effect] {
        let outgoingHostID = activeHostID
        let alreadyDismissing = isDismissalInFlight
        handoffWaitGeneration &+= 1
        rotationGeneration &+= 1
        pendingOrientation = nil
        rotationInFlight = false

        let shouldDismissHost: Bool
        if let outgoingHostID, hostIsPresented {
            phase = .retired(outgoingHostID: outgoingHostID, dismissing: true)
            shouldDismissHost = !alreadyDismissing
        } else {
            phase = .retired(outgoingHostID: nil, dismissing: false)
            shouldDismissHost = false
        }

        return [
            .cancelHandoffWaitTasks,
            .cancelRotationFallback,
            .clearTransitionState(hostID: outgoingHostID),
            .relinquishCleanup(outgoingHostID: outgoingHostID, dismissHost: shouldDismissHost),
        ]
    }
}
