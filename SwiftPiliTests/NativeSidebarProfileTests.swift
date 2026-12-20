import Testing
import UIKit
@testable import SwiftPili

@MainActor
struct NativeSidebarProfileTests {
	@Test func headerReflectsAccountAndUsesLatestSelection() throws {
		let profile = NativeSidebarProfile()
		let tabs = UITabBarController()
		var taps = 0
		profile.update(on: tabs) { taps += 10 }
		let header = try #require(tabs.sidebar.headerContentConfiguration).makeContentView()
		let button = try #require(header.subviews.first as? NavigationProfileButton)
		let title = AccountManager.shared.activeAccount?.name ?? String(localized: "Log In")
		#expect(button.accessibilityLabel == title)
		profile.update(on: tabs) { taps += 1 }
		button.sendActions(for: .touchUpInside)
		#expect(taps == 1)
		profile.detach()
		button.sendActions(for: .touchUpInside)
		#expect(taps == 1 && !button.isEnabled && button.accessibilityLabel == nil)
		#expect(tabs.sidebar.headerContentConfiguration == nil)
	}

	@Test func movingRetiresOldHeaderAndDetachPreservesReplacement() throws {
		let profile = NativeSidebarProfile()
		let first = UITabBarController()
		let second = UITabBarController()
		profile.update(on: first) {}
		let stale = try #require(first.sidebar.headerContentConfiguration)
		profile.update(on: second) {}
		#expect(first.sidebar.headerContentConfiguration == nil)
		let button = try #require(stale.makeContentView().subviews.first as? NavigationProfileButton)
		#expect(!button.isEnabled)
		second.sidebar.headerContentConfiguration = UIListContentConfiguration.cell()
		profile.detach()
		#expect(second.sidebar.headerContentConfiguration is UIListContentConfiguration)
	}

	@Test func topButtonPreservesOtherItemsAndRetiresWhenFolding() throws {
		let profile = NativeSidebarProfile()
		let tabs = UITabBarController()
		let page = UIViewController()
		let existing = UIBarButtonItem(systemItem: .edit)
		page.navigationItem.leftBarButtonItem = existing
		var taps = 0
		profile.update(on: tabs) { taps += 1 }
		profile.install(on: page)
		profile.install(on: page)
		let items = try #require(page.navigationItem.leftBarButtonItems)
		#expect(items.count == 2 && items.last === existing)
		let button = try #require(items.first?.customView as? NavigationProfileButton)
		button.sendActions(for: .touchUpInside)
		#expect(taps == 1)
		profile.detach()
		#expect(page.navigationItem.leftBarButtonItems == [existing])
		button.sendActions(for: .touchUpInside)
		#expect(taps == 1 && button.menu == nil)
	}

	@Test func profileMenuRoutesToActiveSpaceAccountsAndSettings() throws {
		var selected: [NativeSidebarProfile.Action] = []
		let menu = NativeSidebarProfile.menu(mid: 12345) { selected.append($0) }
		for element in menu.children {
			let action = try #require(element as? UIAction)
			let button = UIButton(primaryAction: action)
			button.sendActions(for: .primaryActionTriggered)
		}
		#expect(selected == [.space(12345), .accounts, .settings])
	}

	@Test(arguments: [NativeSidebarProfile.Action.settings, .accounts, .space(452)])
	func profileActionsKeepTheCurrentTab(_ action: NativeSidebarProfile.Action) async throws {
		let scene = try await activeMessageTestScene()
		let window = UIWindow(windowScene: scene)
		let coordinator = AppCoordinator(playbackHookProvider: { nil })
		coordinator.select(.tab(.dynamics))
		let tabs = ShellTabController()
		tabs.tabs = [UITab(title: "Moments", image: nil, identifier: "moments") { _ in
			UINavigationController(rootViewController: UIViewController())
		}]
		window.rootViewController = tabs
		window.isHidden = false
		defer {
			tabs.detach()
			window.isHidden = true
			window.rootViewController = nil
		}
		window.layoutIfNeeded()
		UIView.performWithoutAnimation {
			tabs.openProfileAction(action, coordinator: coordinator, environment: AppServiceEnvironment())
		}
		#expect(coordinator.shellSelection == .tab(.dynamics))
		switch action {
		case .space(let mid):
			#expect(coordinator.stack(for: .dynamics) == [.userSpace(mid)])
			#expect(tabs.profileSheet.root == nil)
		case .accounts, .settings:
			let nav = try #require(tabs.presentedViewController as? UINavigationController)
			#expect(nav.topViewController === tabs.profileSheet.root)
			if action == .accounts {
				#expect(nav.topViewController is AccountSwitcherController)
			} else {
				#expect(nav.topViewController is MinePageSettingsContainer)
			}
			#expect(coordinator.stack(for: .dynamics).isEmpty)
		}
	}
}
