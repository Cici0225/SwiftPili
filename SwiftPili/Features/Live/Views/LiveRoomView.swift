import Observation
import UIKit

@MainActor
final class LiveRoomBroadcasterObservation {
    struct Key: Equatable {
        let uid: Int?
        let account: UInt64
    }

    private var revision: UInt64 = 0
    private var previous: Key?
    private var load: Task<Void, Never>?
    private var read: (() -> Key)?
    private weak var stage: LiveRoomStageState?
    private var fetch: (@MainActor (Int?) async -> Void)?

    func start(stage: LiveRoomStageState, read: @escaping () -> Key,
               fetch: @escaping @MainActor (Int?) async -> Void) {
        stop()
        self.stage = stage
        self.read = read
        self.fetch = fetch
        observe()
    }

    func stop() {
        revision &+= 1
        load?.cancel()
        load = nil
        read = nil
        fetch = nil
        stage = nil
    }

    private func observe() {
        guard let read, let fetch else { return }
        let key = withObservationTracking {
            read()
        } onChange: { [weak self, revision] in
            Task { @MainActor in
                guard let self, self.revision == revision else { return }
                self.observe()
            }
        }
        guard load == nil || key != previous else { return }
        if let previous, previous.account != key.account { stage?.resetAccount() }
        previous = key
        load?.cancel()
        load = Task {
            guard !Task.isCancelled else { return }
            await fetch(key.uid)
        }
    }
}

extension LiveRoomStageState {
    func enter(model: LiveRoomViewModel, accounts: AccountManager, auth: AuthManager) {
        appear()
        broadcaster.start(stage: self, read: {
            .init(uid: model.roomInfo?.uid, account: accounts.identityRevision)
        }, fetch: { uid in
            await model.loadBroadcaster(uid: uid, authManager: auth)
        })
    }

    func bindRoute(roomID: Int, model: LiveRoomViewModel, player: PlayerViewModel,
                   admitted: @escaping @MainActor () -> Bool) {
        observeRoute(admitted: admitted, activate: {
            guard admitted() else { return }
            player.endForeignOwnerForRouteActivation(incomingOwner: PlayerViewModel.liveOwner(roomID))
            await model.load(roomID: roomID, requestAdmission: admitted)
        }, depart: {
            model.revokeLoadForRouteDeparture()
            player.pauseForRouteDeparture(lease: model.playerOwnerLease)
        })
    }

    func leave(foreground: Bool, model: LiveRoomViewModel, player: PlayerViewModel) {
        disappear(foreground: foreground) {
            let lease = model.playerOwnerLease
            guard model.endPlayback() == .ownershipEnded else { return false }
            model.disconnect()
            if let mode = scale.restore(lease, current: player.currentOwnerLease) {
                player.scaleMode = mode
            }
            return true
        }
    }
}

@MainActor
@Observable
final class LivePresentationFlags {
    var immersive = false
    var ownsTouch = false
}
