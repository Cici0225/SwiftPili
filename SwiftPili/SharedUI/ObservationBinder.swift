import Foundation
import Observation

/// Enforces a strict unidirectional `derive -> diff -> apply` boundary for UIKit hosts
/// observing `@Observable` models.
///
/// Invariants:
/// 1. `derive` runs exclusively inside `withObservationTracking` (pure state reads only).
/// 2. `apply` runs exclusively outside `withObservationTracking`, so imperative UIKit updates
///    cannot leak high-frequency observable reads back into the observation scope.
/// 3. Multiple synchronous mutations in one turn coalesce into a single refresh.
/// 4. When `Snapshot: Equatable` (or an explicit comparator is provided), `apply` is skipped
///    whenever the derived snapshot did not change.
/// 5. `suspend()` / `resume()` pauses observation while offscreen or backgrounded and
///    reconciles once resumed.
@MainActor
final class ObservationBinder<Snapshot> {
    private var generation: UInt64 = 0
    private var refreshScheduled = false
    private var isSuspended = false
    private var isActive = false
    private var lastSnapshot: Snapshot?
    private var derive: (() -> Snapshot)?
    private var apply: ((Snapshot, Snapshot?) -> Void)?
    private var isEqual: ((Snapshot, Snapshot) -> Bool)?

    var isObserving: Bool { isActive && !isSuspended }

    init() {}

    /// Bind and immediately run the first derive/apply pass (unless currently suspended).
    func start(
        derive: @escaping () -> Snapshot,
        apply: @escaping (Snapshot, Snapshot?) -> Void
    ) where Snapshot: Equatable {
        start(derive: derive, equals: ==, apply: apply)
    }

    /// Bind with an optional custom equality comparator (still enforces pure-derive isolation,
    /// single-turn coalescing, and suspension).
    func start(
        derive: @escaping () -> Snapshot,
        equals: ((Snapshot, Snapshot) -> Bool)? = nil,
        apply: @escaping (Snapshot, Snapshot?) -> Void
    ) {
        self.derive = derive
        self.apply = apply
        self.isEqual = equals
        isActive = true
        lastSnapshot = nil
        if !isSuspended {
            refreshNow(forceApply: true)
        }
    }

    /// Re-evaluate synchronously (e.g., after trait, layout, or binding updates).
    func invalidate(forceApply: Bool = false) {
        guard isActive, !isSuspended else { return }
        refreshNow(forceApply: forceApply)
    }

    /// Pause observation (e.g., view left window or backgrounded) and cancel pending hops.
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        generation &+= 1
        refreshScheduled = false
    }

    /// Resume observation and reconcile any state changes that occurred while suspended.
    func resume(forceApply: Bool = false) {
        guard isSuspended else { return }
        isSuspended = false
        guard isActive else { return }
        refreshNow(forceApply: forceApply)
    }

    /// Permanently stop observing and release captured closures.
    func stop() {
        isActive = false
        isSuspended = false
        generation &+= 1
        refreshScheduled = false
        lastSnapshot = nil
        derive = nil
        apply = nil
        isEqual = nil
    }

    private func scheduleRefresh() {
        guard isActive, !isSuspended, !refreshScheduled else { return }
        refreshScheduled = true
        let token = generation
        Task { @MainActor [weak self] in
            guard let self, self.isActive, !self.isSuspended, self.generation == token else { return }
            self.refreshScheduled = false
            self.refreshNow(forceApply: false)
        }
    }

    private func refreshNow(forceApply: Bool) {
        guard isActive, !isSuspended, let derive, let apply else { return }
        generation &+= 1
        let token = generation
        refreshScheduled = false
        let next = withObservationTracking {
            derive()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.scheduleRefresh()
            }
        }
        let previous = lastSnapshot
        if !forceApply, let previous, let isEqual, isEqual(previous, next) {
            return
        }
        lastSnapshot = next
        apply(next, previous)
    }
}
