import Foundation

/// Routes navigation after the originating window's session has checked focus.
@MainActor
enum AppKeyboardNavigationRouter {
    @discardableResult
    static func handle(
        _ action: AppKeyboardAction,
        coordinator: AppCoordinator,
        isFullscreenActive: () -> Bool = {
            guard let player = PlayerViewModel.existingShared else { return false }
            return player.isFullscreen || player.isFullscreenPresentationActive
        },
        exitFullscreen: () -> Void = {
            PlayerViewModel.existingShared?.exitFullscreen()
        },
        postFocusSearch: (() -> Void)? = nil,
        postRefresh: ((AppTab) -> Void)? = nil
    ) -> Bool {
        func focusSearch() {
            if let postFocusSearch { postFocusSearch() }
            else { coordinator.requestSearchFocus() }
        }
        switch action {
        case .selectTab(let index):
            guard let targetTab = AppKeyboardAction.tab(forShortcutIndex: index) else {
                return false
            }
            if isFullscreenActive() {
                exitFullscreen()
            }
            coordinator.select(.tab(targetTab))
            if targetTab == .search {
                focusSearch()
            }
            return true

        case .openSearch:
            if isFullscreenActive() {
                exitFullscreen()
            }
            if coordinator.selectedSidebarRow != nil {
                coordinator.selectedSidebarRow = nil
            }
            if coordinator.selectedTab != .search {
                coordinator.selectedTab = .search
            } else if !coordinator.stack(for: .search).isEmpty {
                coordinator.handleTabReselect(.search)
            }
            focusSearch()
            return true

        case .refreshCurrent:
            if let postRefresh { postRefresh(coordinator.selectedTab) }
            else {
                NotificationCenter.default.post(
                    name: .appKeyboardRefreshRequested, object: coordinator,
                    userInfo: ["tab": coordinator.selectedTab.sidebarCustomizationID]
                )
            }
            return true

        case .navigateBack:
            if isFullscreenActive() {
                exitFullscreen()
                return true
            }
            coordinator.goBack()
            return true

        case .togglePlayPause, .seekBackward, .seekForward,
             .toggleFullscreen, .toggleDanmaku, .toggleMute:
            return false
        }
    }
}

extension AppCoordinator {
    func requestSearchFocus() {
        guard shellSelection == .tab(.search) else { return }
        searchFocusRevision = contentLinkNavigationRevision
        NotificationCenter.default.post(name: .appKeyboardFocusSearchRequested, object: self)
    }

    // The destination may still be mounting when the command changes tabs.
    func consumeSearchFocus() -> Bool {
        guard shellSelection == .tab(.search), searchFocusRevision == contentLinkNavigationRevision else { return false }
        searchFocusRevision = nil
        return true
    }
}
