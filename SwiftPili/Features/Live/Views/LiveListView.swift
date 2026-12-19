import Foundation

@MainActor
enum LiveRootPage {
    static func make(_ input: ShellRootInput) -> ShellRootPage {
        let coordinator = input.coordinator
        let auth = input.environment.authManager
        let accounts = input.environment.accountManager
        let revision = accounts.identityRevision
        let generation = auth.sessionGeneration
        let loggedIn = auth.isLoggedIn
        let controller = LiveListPageController(model: LiveListViewModel(), isLoggedIn: { auth.isLoggedIn }) { room, zoom in
            guard accounts.identityRevision == revision, auth.sessionGeneration == generation,
                  auth.isLoggedIn == loggedIn else { return }
            coordinator.navigate(to: .liveRoom(room, zoom: zoom))
        }
        return ShellRootPage(controller) { _, _ in }
    }
}
