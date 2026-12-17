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
}
