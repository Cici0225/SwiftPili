import Observation
import UIKit

@MainActor
final class HomePageObservation: NSObject {
    @MainActor @Observable
    fileprivate final class Subscription {
        var active = true
    }

    let coordinator: AppCoordinator
    let channels: HomeChannelPreferences
    private let defaults: UserDefaults
    let isLoggedIn: @MainActor () -> Bool
    private let badge: @MainActor () -> String?
    private let account = AccountManager.shared.identityRevision
    private var onChange: (() -> Void)?
    private var subscription: Subscription?

    init(coordinator: AppCoordinator, channels: HomeChannelPreferences = .shared, defaults: UserDefaults = .standard,
         isLoggedIn: @escaping @MainActor () -> Bool = { AuthManager.shared.isLoggedIn },
         badge: @escaping @MainActor () -> String? = { MessageUnreadCenter.shared.badgeText }) {
        self.coordinator = coordinator
        self.channels = channels
        self.defaults = defaults
        self.isLoggedIn = isLoggedIn
        self.badge = badge
    }

    var currentAccount: Bool { account == AccountManager.shared.identityRevision }

    func start(onChange: @escaping () -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: UserDefaults.didChangeNotification, object: defaults)
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        onChange = nil
        // Invalidate the one-shot read even if none of its shared stores change again.
        subscription?.active = false
        subscription = nil
    }

    @objc nonisolated private func preferencesChanged() {
        Task { @MainActor [weak self] in self?.onChange?() }
    }

    struct Snapshot {
        let header: HomePageHeader
        let layout: HomeLayoutMode
        let showsHero: Bool
        let selected: Bool
        let scrollTick: Int
    }

    func snapshot(regular: Bool) -> Snapshot {
        // Host insets, traits and defaults may change independently of the one-shot observer.
        guard subscription == nil else { return read(regular: regular) }
        let token = Subscription()
        subscription = token
        return withObservationTracking {
            _ = token.active
            _ = AccountManager.shared.identityRevision
            return read(regular: regular)
        } onChange: { [weak self, weak token] in
            Task { @MainActor in
                guard let self, let token, self.subscription === token, let onChange = self.onChange else { return }
                self.subscription = nil
                onChange()
            }
        }
    }

    private func read(regular: Bool) -> Snapshot {
        let loggedIn = isLoggedIn()
        let header = HomePageHeader(
            visible: channels.visibleSections, regular: regular, loggedIn: loggedIn,
            badge: loggedIn ? badge() : nil, reduceTransparency: UIAccessibility.isReduceTransparencyEnabled,
            theme: AccentStore.shared.theme, scope: AccentStore.shared.scope
        )
        return Snapshot(header: header,
                        layout: HomeLayoutMode(rawValue: defaults.string(forKey: HomeLayoutMode.storageKey) ?? "") ?? .grid,
                        showsHero: defaults.object(forKey: HomeLayoutMode.showsHeroKey) as? Bool ?? true,
                        selected: coordinator.selectedTab == .home, scrollTick: coordinator.scrollToTopTick)
    }
}
