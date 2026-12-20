import UIKit

extension ShellTabController: UITabBarController.Sidebar.Delegate {
	func tabBarController(_ tabBarController: UITabBarController, sidebar: UITabBarController.Sidebar,
						  itemFor request: UITabSidebarItem.Request) -> UITabSidebarItem {
		let item = UITabSidebarItem(request: request)
		if case .tab(let tab) = request.content, case .row(let row) = NativeTabCatalog.selection(for: tab) {
			var content = item.defaultContentConfiguration()
			content.text = NSLocalizedString(row.titleKey, comment: "")
			item.contentConfiguration = content
		}
		return item
	}

	func tabBarController(_ tabBarController: UITabBarController,
						  sidebarVisibilityWillChange sidebar: UITabBarController.Sidebar,
						  animator: UITabBarController.Sidebar.Animating) {
		profile.transition(sidebar: sidebar, animator: animator)
	}

	func openProfileAction(_ action: NativeSidebarProfile.Action, coordinator: AppCoordinator,
						   environment: AppServiceEnvironment) {
		guard presentedViewController == nil, profileSheet.root == nil else { return }
		switch action {
		case .space(let mid):
			coordinator.navigate(to: .userSpace(mid))
		case .accounts:
			let page = AccountSwitcherController(store: environment.accountManager)
			page.onSwitch = { [weak self] in self?.profileSheet.dismiss() }
			presentProfilePage(page) { [weak page] in page?.tearDown() }
		case .settings:
			let hub = SettingsHubPageController(style: .insetGrouped)
				.searchable(placeholder: String(localized: "Search settings"))
			hub.updateRoutes(
				openUser: { [weak self] mid in
					self?.profileSheet.dismiss { coordinator.navigate(to: .userSpace(mid)) }
				},
				openVideo: { [weak self] target in
					self?.profileSheet.dismiss { _ = coordinator.navigateToVideo(target) }
				},
				openLink: { [weak self, openURL = environment.openURL] url in
					self?.profileSheet.dismiss { openURL(url) }
				},
				accounts: environment.accountManager, auth: environment.authManager
			)
			presentProfilePage(MinePageSettingsContainer(hub)) { [weak hub] in hub?.tearDown() }
		}
	}

	private func presentProfilePage(_ page: UIViewController, cleanup: @escaping () -> Void) {
		page.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction {
			[weak self] _ in self?.profileSheet.dismiss()
		})
		profileSheet.present(page, from: self, detents: [.medium(), .large()], configure: { nav, _ in
			nav.configureReadingSheet()
		}, cleanup: cleanup)
	}
}
