import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("FullscreenTransitionMachine")
struct FullscreenTransitionMachineTests {
    // MARK: - Helpers

    private func env(
        supportsOrientationLock: Bool = false,
        wantsFullscreen: Bool = false,
        isPortraitContent: Bool = false,
        hostIsPresented: Bool = false,
        hasUsableFullscreenSurface: Bool = false,
        hasUsableInlineSurface: Bool = false,
        hasTransitionCover: Bool = false,
        sceneWillRotate: @escaping (UIInterfaceOrientationMask) -> Bool = { _ in false }
    ) -> FullscreenTransitionMachine.Environment {
        FullscreenTransitionMachine.Environment(
            supportsOrientationLock: supportsOrientationLock,
            wantsFullscreen: wantsFullscreen,
            isPortraitContent: isPortraitContent,
            hostIsPresented: hostIsPresented,
            hasUsableFullscreenSurface: hasUsableFullscreenSurface,
            hasUsableInlineSurface: hasUsableInlineSurface,
            hasTransitionCover: hasTransitionCover,
            sceneWillRotate: sceneWillRotate
        )
    }

    private func advanceToEnteringReady(
        _ machine: inout FullscreenTransitionMachine,
        hostID: UUID,
        supportsOrientationLock: Bool = false
    ) {
        _ = machine.reserveNewHost(hostID: hostID)
        _ = machine.beginPresent(hostID: hostID)
        _ = machine.presentCompleted(
            hostID: hostID,
            env: env(
                supportsOrientationLock: supportsOrientationLock,
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                hasTransitionCover: false
            )
        )
    }

    private func advanceToFullscreen(
        _ machine: inout FullscreenTransitionMachine,
        hostID: UUID
    ) {
        advanceToEnteringReady(&machine, hostID: hostID)
        _ = machine.reconcile(env: env(wantsFullscreen: true, hostIsPresented: true))
        _ = machine.enterAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: true)
    }

    // MARK: - 1. Happy path

    @Test("Happy path: enter -> settle -> leave -> inline reattach -> dismiss -> inline")
    func happyPathFullLifecycle() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        #expect(machine.phase == .inline)
        #expect(machine.activeHostID == nil)

        let reserveEffects = machine.reserveNewHost(hostID: hostID)
        #expect(machine.phase == .reserved(hostID: hostID))
        #expect(machine.rotationGeneration == 1)
        #expect(reserveEffects == [.syncTransitionState(hostID: hostID, phase: .entering)])

        let presentReconcileEffects = machine.reconcile(env: env(wantsFullscreen: true))
        #expect(presentReconcileEffects == [.presentReservedHost(hostID: hostID)])

        let beginPresentEffects = machine.beginPresent(hostID: hostID)
        #expect(machine.phase == .presenting(hostID: hostID, leaveRequested: false))
        #expect(beginPresentEffects.contains(.log(event: "presentRequested", detail: "style:overFullScreen")))

        let presentCompletedEffects = machine.presentCompleted(
            hostID: hostID,
            env: env(
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                hasTransitionCover: false
            )
        )
        #expect(machine.phase == .enteringReady(hostID: hostID))
        #expect(presentCompletedEffects.contains(.clearTransitionCover(hostID: hostID)))
        #expect(presentCompletedEffects.contains(.reconcile))

        let enterReconcileEffects = machine.reconcile(env: env(wantsFullscreen: true, hostIsPresented: true))
        #expect(machine.phase == .animatingEnter(hostID: hostID, drivenByRotation: false))
        #expect(enterReconcileEffects == [.beginEnterAnimation(hostID: hostID)])

        let enterDoneEffects = machine.enterAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: true)
        #expect(machine.phase == .fullscreen(hostID: hostID))
        #expect(machine.isFullscreen)
        #expect(enterDoneEffects.contains(.syncTransitionState(hostID: hostID, phase: .fullscreen)))
        #expect(enterDoneEffects.contains(.activateFullscreenKeyboard))

        let leaveReconcileEffects = machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: true))
        #expect(machine.phase == .animatingLeave(hostID: hostID, drivenByRotation: false))
        #expect(leaveReconcileEffects.contains(.syncTransitionState(hostID: hostID, phase: .leaving)))
        #expect(leaveReconcileEffects.contains(.beginLeaveAnimation(hostID: hostID)))

        let leaveDoneEffects = machine.leaveAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: false)
        #expect(machine.phase == .leavingReady(hostID: hostID))
        #expect(leaveDoneEffects == [.completeLeaveAndDismiss(hostID: hostID, source: "leaveAnimation")])

        let reattachEffects = machine.beginInlineReattachWait(
            hostID: hostID,
            source: "leaveAnimation",
            env: env(wantsFullscreen: false, hostIsPresented: true, hasUsableInlineSurface: true)
        )
        let waitGen = machine.handoffWaitGeneration
        #expect(machine.phase == .awaitingInlineSurface(
            hostID: hostID,
            waitGeneration: waitGen,
            commitScheduled: true,
            source: "leaveAnimation"
        ))
        #expect(reattachEffects.contains(.scheduleInlineReattachDismissal(
            hostID: hostID,
            generation: waitGen,
            source: "leaveAnimation"
        )))

        let finishReattachEffects = machine.finishInlineReattach(
            hostID: hostID,
            generation: waitGen,
            source: "leaveAnimation",
            env: env(wantsFullscreen: false, hostIsPresented: true, hasUsableInlineSurface: true)
        )
        #expect(machine.phase == .dismissing(hostID: hostID))
        #expect(machine.isDismissalInFlight)
        #expect(finishReattachEffects.contains(.dismissHost(hostID: hostID, animated: false)))

        let dismissedEffects = machine.hostDidDismiss(
            hostID: hostID,
            isCurrentCoordinator: true,
            source: "leaveAnimation"
        )
        #expect(machine.phase == .inline)
        #expect(machine.activeHostID == nil)
        #expect(dismissedEffects.contains(.finalizeHostDismissal(
            hostID: hostID,
            source: "leaveAnimation",
            clearSessionState: true
        )))
    }

    // MARK: - 2. Surface handoff wait & timeout during enter

    @Test("Surface handoff wait ignores stale timeout, accepts attachment & matching finish")
    func enterSurfaceHandoffWaitAndTimeout() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        _ = machine.reserveNewHost(hostID: hostID)
        _ = machine.applyOrientation(
            mask: .landscape,
            label: "landscape",
            env: env(supportsOrientationLock: true, wantsFullscreen: true)
        )
        _ = machine.beginPresent(hostID: hostID)

        let waitEffects = machine.presentCompleted(
            hostID: hostID,
            env: env(
                supportsOrientationLock: true,
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: false,
                hasTransitionCover: true
            )
        )
        let waitGen = machine.handoffWaitGeneration
        #expect(machine.phase == .awaitingFullscreenSurface(
            hostID: hostID,
            waitGeneration: waitGen,
            commitScheduled: false
        ))
        #expect(waitEffects.contains(.startEnterSurfaceTimeout(hostID: hostID, generation: waitGen)))

        // Stale generation timeout is ignored
        let staleEffects = machine.finishEnterSurfaceReadiness(
            hostID: hostID,
            generation: waitGen + 99,
            reason: "timeout",
            env: env(supportsOrientationLock: true, wantsFullscreen: true, hasUsableFullscreenSurface: true)
        )
        #expect(staleEffects.isEmpty)
        #expect(machine.isAwaitingEnterSurface)

        // Surface attaches -> schedules commit
        let attachEffects = machine.surfaceAttachmentChanged(
            hostID: hostID,
            env: env(supportsOrientationLock: true, wantsFullscreen: true, hasUsableFullscreenSurface: true)
        )
        #expect(machine.phase == .awaitingFullscreenSurface(
            hostID: hostID,
            waitGeneration: waitGen,
            commitScheduled: true
        ))
        #expect(attachEffects == [.scheduleEnterSurfaceReadyCommit(
            hostID: hostID,
            generation: waitGen,
            reason: "surfaceAttached"
        )])

        // Duplicate attachment change does not re-schedule
        let duplicateAttach = machine.surfaceAttachmentChanged(
            hostID: hostID,
            env: env(supportsOrientationLock: true, wantsFullscreen: true, hasUsableFullscreenSurface: true)
        )
        #expect(duplicateAttach.isEmpty)

        // Matching finish clears cover, commits pending orientation, reconciles
        let finishEffects = machine.finishEnterSurfaceReadiness(
            hostID: hostID,
            generation: waitGen,
            reason: "surfaceAttached",
            env: env(
                supportsOrientationLock: true,
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                hasTransitionCover: true,
                sceneWillRotate: { _ in true }
            )
        )
        #expect(machine.phase == .enteringReady(hostID: hostID))
        #expect(machine.pendingOrientation == nil)
        #expect(machine.rotationInFlight)
        #expect(finishEffects.contains(.clearTransitionCover(hostID: hostID)))
        #expect(finishEffects.contains(.applySceneOrientation(
            .init(mask: .landscape, label: "landscape"),
            generation: machine.rotationGeneration,
            willRotate: true,
            reason: "enterSurfaceReady"
        )))
        #expect(finishEffects.contains(.reconcile))
    }

    @Test("Enter surface timeout without usable surface does not clear cover prematurely")
    func enterSurfaceTimeoutWithoutUsableSurface() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        _ = machine.reserveNewHost(hostID: hostID)
        _ = machine.beginPresent(hostID: hostID)
        _ = machine.presentCompleted(
            hostID: hostID,
            env: env(wantsFullscreen: true, hostIsPresented: true, hasUsableFullscreenSurface: false)
        )
        let waitGen = machine.handoffWaitGeneration

        let effects = machine.finishEnterSurfaceReadiness(
            hostID: hostID,
            generation: waitGen,
            reason: "timeout",
            env: env(wantsFullscreen: true, hostIsPresented: true, hasUsableFullscreenSurface: false)
        )
        #expect(machine.phase == .enteringReady(hostID: hostID))
        #expect(!effects.contains(.clearTransitionCover(hostID: hostID)))
        #expect(effects.contains(.reconcile))
    }

    // MARK: - 3. Rapid leave during in-flight presentation

    @Test("Rapid leave during in-flight presentation defers leave until presentCompleted")
    func rapidLeaveDuringPresent() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        _ = machine.reserveNewHost(hostID: hostID)
        _ = machine.applyOrientation(
            mask: .landscape,
            label: "landscape",
            env: env(supportsOrientationLock: true, wantsFullscreen: true)
        )
        _ = machine.beginPresent(hostID: hostID)

        let leaveReconcile = machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: false))
        #expect(machine.phase == .presenting(hostID: hostID, leaveRequested: true))
        #expect(machine.transitionStatePhase == .leaving)
        #expect(leaveReconcile.contains(.syncTransitionState(hostID: hostID, phase: .leaving)))
        #expect(!leaveReconcile.contains(.beginLeaveAnimation(hostID: hostID)))

        // Duplicate reconcile while already leaveRequested is a no-op
        #expect(machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: false)).isEmpty)

        // Present completes with wantsFullscreen == false -> immediately leavingReady, commits orientation, reconciles
        let completedEffects = machine.presentCompleted(
            hostID: hostID,
            env: env(
                supportsOrientationLock: true,
                wantsFullscreen: false,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                sceneWillRotate: { _ in false }
            )
        )
        #expect(machine.phase == .leavingReady(hostID: hostID))
        #expect(machine.pendingOrientation == nil)
        #expect(completedEffects.contains(.syncTransitionState(hostID: hostID, phase: .leaving)))
        #expect(completedEffects.contains(.applySceneOrientation(
            .init(mask: .landscape, label: "landscape"),
            generation: machine.rotationGeneration,
            willRotate: false,
            reason: "presented"
        )))
        #expect(completedEffects.contains(.reconcile))
    }

    // MARK: - 4. Re-enter while leaving / awaiting inline reattach

    @Test("Re-enter from leavingReady with usable surface enters enteringReady directly")
    func reenterFromLeavingReadyWithUsableSurface() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        advanceToFullscreen(&machine, hostID: hostID)
        _ = machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: true))
        _ = machine.leaveAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: false)
        #expect(machine.phase == .leavingReady(hostID: hostID))

        let prevRotGen = machine.rotationGeneration
        let effects = machine.reenterLeavingHost(
            hostID: hostID,
            hasTransitionCoverToInstall: true,
            env: env(wantsFullscreen: true, hostIsPresented: true, hasUsableFullscreenSurface: true)
        )
        #expect(machine.rotationGeneration == prevRotGen &+ 1)
        #expect(machine.phase == .enteringReady(hostID: hostID))
        #expect(effects.contains(.cancelHandoffWaitTasks))
        #expect(effects.contains(.cancelRotationFallback))
        #expect(effects.contains(.syncTransitionState(hostID: hostID, phase: .entering)))
        #expect(effects.contains(.clearTransitionCover(hostID: hostID)))
        #expect(!effects.contains(.installTransitionCoverIfNeeded(hostID: hostID)))
    }

    @Test("Re-enter from awaitingInlineSurface installs cover and arms enter surface readiness wait")
    func reenterFromAwaitingInlineSurface() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        advanceToFullscreen(&machine, hostID: hostID)
        _ = machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: true))
        _ = machine.leaveAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: false)
        _ = machine.beginInlineReattachWait(
            hostID: hostID,
            source: "leaveAnimation",
            env: env(wantsFullscreen: false, hostIsPresented: true, hasUsableInlineSurface: false)
        )
        #expect(machine.isAwaitingInlineSurface)

        let prevRotGen = machine.rotationGeneration
        let effects = machine.reenterLeavingHost(
            hostID: hostID,
            hasTransitionCoverToInstall: true,
            env: env(
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                hasTransitionCover: false
            )
        )
        #expect(machine.rotationGeneration == prevRotGen &+ 1)
        #expect(machine.isAwaitingEnterSurface)
        #expect(effects.contains(.cancelHandoffWaitTasks))
        #expect(effects.contains(.installTransitionCoverIfNeeded(hostID: hostID)))
        #expect(effects.contains(.scheduleEnterSurfaceReadyCommit(
            hostID: hostID,
            generation: machine.handoffWaitGeneration,
            reason: "alreadyUsable"
        )))
    }

    @Test("Re-enter from leavingReady without usable surface installs cover and waits for surface timeout")
    func reenterFromLeavingReadyWithoutUsableSurface() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        advanceToFullscreen(&machine, hostID: hostID)
        _ = machine.reconcile(env: env(wantsFullscreen: false, hostIsPresented: true))
        _ = machine.leaveAnimationCompleted(hostID: hostID, completed: true, wantsFullscreen: false)

        let effects = machine.reenterLeavingHost(
            hostID: hostID,
            hasTransitionCoverToInstall: true,
            env: env(
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: false,
                hasTransitionCover: false
            )
        )
        #expect(machine.isAwaitingEnterSurface)
        #expect(effects.contains(.installTransitionCoverIfNeeded(hostID: hostID)))
        #expect(effects.contains(.startEnterSurfaceTimeout(
            hostID: hostID,
            generation: machine.handoffWaitGeneration
        )))
    }

    // MARK: - 5. Orientation rejection & rotation fallback timeout

    @Test("Orientation rejection clears rotationInFlight for matching generation only")
    func orientationRejectionAndStaleGeneration() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToEnteringReady(&machine, hostID: hostID, supportsOrientationLock: true)

        let applyEffects = machine.applyOrientation(
            mask: .landscape,
            label: "landscape",
            env: env(
                supportsOrientationLock: true,
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                sceneWillRotate: { $0 == .landscape }
            )
        )
        let gen = machine.rotationGeneration
        #expect(machine.rotationInFlight)
        #expect(applyEffects.contains(.applySceneOrientation(
            .init(mask: .landscape, label: "landscape"),
            generation: gen,
            willRotate: true,
            reason: "hostPresented"
        )))

        // Stale generation is ignored
        #expect(machine.rotationRejected(hostID: hostID, generation: gen - 1).isEmpty)
        #expect(machine.rotationInFlight)

        // Matching generation clears rotationInFlight and reconciles
        let rejectEffects = machine.rotationRejected(hostID: hostID, generation: gen)
        #expect(!machine.rotationInFlight)
        #expect(rejectEffects == [.cancelRotationFallback, .reconcile])
    }

    @Test("Rotation fallback timeout clears rotationInFlight and reconciles")
    func rotationFallbackTimeout() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToEnteringReady(&machine, hostID: hostID, supportsOrientationLock: true)

        _ = machine.applyOrientation(
            mask: .landscape,
            label: "landscape",
            env: env(
                supportsOrientationLock: true,
                wantsFullscreen: true,
                hostIsPresented: true,
                hasUsableFullscreenSurface: true,
                sceneWillRotate: { _ in true }
            )
        )
        let gen = machine.rotationGeneration
        #expect(machine.rotationInFlight)

        // Stale generation ignored
        #expect(machine.rotationFallbackTimedOut(hostID: hostID, generation: gen + 1).isEmpty)
        #expect(machine.rotationInFlight)

        // Matching generation clears rotationInFlight
        let timeoutEffects = machine.rotationFallbackTimedOut(hostID: hostID, generation: gen)
        #expect(!machine.rotationInFlight)
        #expect(timeoutEffects == [.reconcile])
    }

    // MARK: - 6. Phone rotation-driven enter & leave

    @Test("Phone rotation-driven enter rejects portrait size, accepts landscape, settles fullscreen")
    func phoneRotationDrivenEnter() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToEnteringReady(&machine, hostID: hostID, supportsOrientationLock: true)

        let phoneEnterEnv = env(
            supportsOrientationLock: true,
            wantsFullscreen: true,
            isPortraitContent: false,
            hostIsPresented: true,
            hasUsableFullscreenSurface: true
        )

        let rejected = machine.hostRotationWillBegin(
            hostID: hostID,
            isLandscapeSize: false,
            env: phoneEnterEnv
        )
        #expect(rejected.decision == .init(generation: 0, mode: .steady))
        #expect(rejected.effects.isEmpty)
        #expect(machine.phase == .enteringReady(hostID: hostID))

        let accepted = machine.hostRotationWillBegin(
            hostID: hostID,
            isLandscapeSize: true,
            env: phoneEnterEnv
        )
        #expect(accepted.decision == .init(generation: machine.rotationGeneration, mode: .entering))
        #expect(machine.phase == .animatingEnter(hostID: hostID, drivenByRotation: true))

        let settledEffects = machine.hostDidCompleteRotation(
            hostID: hostID,
            completedMode: .entering,
            generation: accepted.decision.generation,
            cancelled: false,
            env: phoneEnterEnv
        )
        #expect(machine.phase == .fullscreen(hostID: hostID))
        #expect(settledEffects.contains(.syncTransitionState(hostID: hostID, phase: .fullscreen)))
        #expect(settledEffects.contains(.activateFullscreenKeyboard))
        #expect(settledEffects.contains(.log(event: "enterRotationSettled", detail: nil)))
    }

    @Test("Phone rotation-driven leave ignores landscape size, accepts portrait, emits completeLeaveAndDismiss")
    func phoneRotationDrivenLeave() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToFullscreen(&machine, hostID: hostID)

        let phoneLeaveEnv = env(
            supportsOrientationLock: true,
            wantsFullscreen: false,
            isPortraitContent: false,
            hostIsPresented: true,
            hasUsableFullscreenSurface: true
        )

        let ignored = machine.hostRotationWillBegin(
            hostID: hostID,
            isLandscapeSize: true,
            env: phoneLeaveEnv
        )
        #expect(ignored.decision == .init(generation: 0, mode: .steady))
        #expect(ignored.effects.isEmpty)
        #expect(machine.phase == .fullscreen(hostID: hostID))

        let accepted = machine.hostRotationWillBegin(
            hostID: hostID,
            isLandscapeSize: false,
            env: phoneLeaveEnv
        )
        #expect(accepted.decision == .init(generation: machine.rotationGeneration, mode: .leaving))
        #expect(machine.phase == .animatingLeave(hostID: hostID, drivenByRotation: true))
        #expect(accepted.effects.contains(.syncTransitionState(hostID: hostID, phase: .leaving)))

        let completedEffects = machine.hostDidCompleteRotation(
            hostID: hostID,
            completedMode: .leaving,
            generation: accepted.decision.generation,
            cancelled: false,
            env: phoneLeaveEnv
        )
        #expect(machine.phase == .leavingReady(hostID: hostID))
        #expect(completedEffects.contains(.completeLeaveAndDismiss(hostID: hostID, source: "rotationCompletion")))
    }

    // MARK: - 7. Cancelled rotation during enter

    @Test("Cancelled rotation during enter returns to enteringReady and reconciles without settling fullscreen")
    func cancelledEnterRotationDoesNotSettleFullscreen() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToEnteringReady(&machine, hostID: hostID, supportsOrientationLock: true)

        let phoneEnterEnv = env(
            supportsOrientationLock: true,
            wantsFullscreen: true,
            isPortraitContent: false,
            hostIsPresented: true,
            hasUsableFullscreenSurface: true
        )

        let started = machine.hostRotationWillBegin(
            hostID: hostID,
            isLandscapeSize: true,
            env: phoneEnterEnv
        )
        #expect(machine.phase == .animatingEnter(hostID: hostID, drivenByRotation: true))

        let effects = machine.hostDidCompleteRotation(
            hostID: hostID,
            completedMode: .entering,
            generation: started.decision.generation,
            cancelled: true,
            env: phoneEnterEnv
        )
        #expect(machine.phase == .enteringReady(hostID: hostID))
        #expect(!machine.isFullscreen)
        #expect(effects.contains(.reconcile))
        #expect(!effects.contains(.activateFullscreenKeyboard))
    }

    // MARK: - 8. Presentation refused

    @Test("Presentation refused emits completeLeaveAndDismiss(source: presentationRefused)")
    func presentationRefused() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()

        _ = machine.reserveNewHost(hostID: hostID)
        _ = machine.beginPresent(hostID: hostID)

        let effects = machine.presentCompleted(
            hostID: hostID,
            env: env(wantsFullscreen: true, hostIsPresented: false)
        )
        #expect(machine.phase == .leavingReady(hostID: hostID))
        #expect(effects == [.completeLeaveAndDismiss(hostID: hostID, source: "presentationRefused")])
    }

    // MARK: - 9. Cancel reserved host (unpresented vs presented)

    @Test("Cancel reserved host resets to inline when unpresented and keeps host when presented")
    func cancelReservedHostUnpresentedAndPresented() {
        var unpresented = FullscreenTransitionMachine()
        let hostA = UUID()
        _ = unpresented.reserveNewHost(hostID: hostA)
        _ = unpresented.applyOrientation(
            mask: .landscape,
            label: "landscape",
            env: env(supportsOrientationLock: true, wantsFullscreen: true)
        )
        let cancelUnpresented = unpresented.cancelReservedHost(hostID: hostA, hostIsPresented: false)
        #expect(unpresented.phase == .inline)
        #expect(unpresented.pendingOrientation == nil)
        #expect(!unpresented.rotationInFlight)
        #expect(cancelUnpresented.contains(.cancelUnpresentedReservedHost(hostID: hostA)))
        #expect(cancelUnpresented.contains(.clearTransitionState(hostID: hostA)))

        var presented = FullscreenTransitionMachine()
        let hostB = UUID()
        _ = presented.reserveNewHost(hostID: hostB)
        let cancelPresented = presented.cancelReservedHost(hostID: hostB, hostIsPresented: true)
        #expect(presented.activeHostID == hostB)
        #expect(cancelPresented == [.cancelHandoffWaitTasks, .reconcile])
    }

    // MARK: - 10. Owner replacement

    @Test("relinquishForOwnerReplacement retires once and subsequent hostDidDismiss preserves new owner state")
    func relinquishForOwnerReplacement() {
        var machine = FullscreenTransitionMachine()
        let hostID = UUID()
        advanceToFullscreen(&machine, hostID: hostID)
        let prevRotGen = machine.rotationGeneration

        let firstEffects = machine.relinquishForOwnerReplacement(hostIsPresented: true)
        #expect(machine.phase == .retired(outgoingHostID: hostID, dismissing: true))
        #expect(machine.isRetired)
        #expect(machine.isDismissalInFlight)
        #expect(machine.rotationGeneration == prevRotGen &+ 1)
        #expect(firstEffects == [
            .cancelHandoffWaitTasks,
            .cancelRotationFallback,
            .clearTransitionState(hostID: hostID),
            .relinquishCleanup(outgoingHostID: hostID, dismissHost: true),
        ])

        // Calling again while already dismissing emits dismissHost: false
        let secondEffects = machine.relinquishForOwnerReplacement(hostIsPresented: true)
        #expect(secondEffects.contains(.relinquishCleanup(outgoingHostID: hostID, dismissHost: false)))

        // Subsequent dismissal stays retired with nil host and does NOT clear new owner's session state
        let dismissedEffects = machine.hostDidDismiss(
            hostID: hostID,
            isCurrentCoordinator: true,
            source: "ownerReplacement"
        )
        #expect(machine.phase == .retired(outgoingHostID: nil, dismissing: false))
        #expect(dismissedEffects.contains(.finalizeHostDismissal(
            hostID: hostID,
            source: "ownerReplacement",
            clearSessionState: false
        )))
    }
}
