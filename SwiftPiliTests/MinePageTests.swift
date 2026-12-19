import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native Mine page")
struct MinePageTests {
    @Test func settingsPreserveSidebarPreference() async throws {
        let scene = try await activeMessageTestScene()
        guard scene.traitCollection.userInterfaceIdiom == .pad else { return }
        let window = UIWindow(windowScene: scene)
        let tabs = UITabBarController()
        tabs.mode = .tabSidebar
        let nav = UINavigationController(rootViewController: UIViewController())
        tabs.tabs = [UITab(title: String(localized: "Mine"), image: UIImage(systemName: "person.fill"),
                           identifier: "mine") { _ in nav }]
        window.rootViewController = tabs
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        for hidden in [false, true] {
            UIView.performWithoutAnimation { tabs.sidebar.isHidden = hidden }
            let settings = MinePageSettingsContainer(SettingsHubPageController(style: .insetGrouped)
                .searchable(placeholder: String(localized: "Search settings")))
            UIView.performWithoutAnimation {
                nav.pushViewController(settings, animated: false)
                window.layoutIfNeeded()
            }
            await Task.yield()
            window.layoutIfNeeded()
            #expect(tabs.sidebar.isHidden)
            if !hidden {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let renderer = UIGraphicsImageRenderer(bounds: settings.view.bounds, format: format)
                Attachment.record(renderer.pngData { _ in
                    settings.view.drawHierarchy(in: settings.view.bounds, afterScreenUpdates: true)
                }, named: "PadSettings.png")
            }
            UIView.performWithoutAnimation { _ = nav.popViewController(animated: false) }
            window.layoutIfNeeded()
            #expect(tabs.sidebar.isHidden == hidden)
        }
    }

    @Test func padSettingsPreserveTheSelectedPageAcrossWidthChanges() throws {
        let hub = SettingsHubPageController(style: .insetGrouped)
        let settings = MinePageSettingsContainer(hub)
        settings.traitOverrides.horizontalSizeClass = .regular
        settings.traitOverrides.verticalSizeClass = .regular
        guard settings.traitCollection.userInterfaceIdiom == .pad else { return }
        func layout(_ width: CGFloat) {
            settings.view.frame = CGRect(x: 0, y: 0, width: width, height: 1100)
            settings.view.setNeedsLayout()
            settings.view.layoutIfNeeded()
        }
        layout(834)
        #expect(settings.split && settings.detailNav.isNavigationBarHidden)
        hub.onNavigate?(.category(.playbackBehavior))
        let page = try #require(settings.detailNav.topViewController)
        #expect(settings.title == String(localized: "Settings"))
        let heading = try #require(settings.view.subviews.compactMap { $0 as? UILabel }.first)
        #expect(heading.text == SettingsCategory.playbackBehavior.localizedTitle)
        #expect(heading.frame.minX >= settings.detailNav.view.frame.minX)
        #expect(heading.frame.maxY <= settings.detailNav.view.frame.minY)
        layout(560)
        #expect(heading.isHidden && settings.title == SettingsCategory.playbackBehavior.localizedTitle)
        #expect(!settings.split && hub.view.isHidden && !settings.detailNav.view.isHidden)
        #expect(settings.navigationItem.leftBarButtonItem != nil)
        #expect(settings.detailNav.topViewController === page)
        layout(1024)
        #expect(settings.split && !hub.view.isHidden)
        #expect(settings.navigationItem.leftBarButtonItem == nil)
        #expect(settings.detailNav.topViewController === page)
    }

    @Test func widePadSeparatesRecentHistoryAndRestoresCompactSections() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        defer { page.tearDown() }
        page.traitOverrides.horizontalSizeClass = .regular
        page.traitOverrides.verticalSizeClass = .regular
        guard page.traitCollection.userInterfaceIdiom == .pad else { return }
        page.loadViewIfNeeded()
        page.configure(signedIn: true, hasAccounts: true, sidebar: true)
        let history = try #require(page.view.subviews.compactMap { $0 as? UITableView }.first { $0 !== page.tableView })
        page.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        page.layoutTables(division: nil)
        #expect(!history.isHidden && history.numberOfSections == 1)
        #expect(page.tableView.numberOfSections == 3)
        page.view.frame.size.width = 560
        page.layoutTables(division: nil)
        #expect(history.isHidden && page.tableView.numberOfSections == 4)
        page.configure(signedIn: false, hasAccounts: true, sidebar: true)
        page.view.frame.size.width = 1024
        page.layoutTables(division: nil)
        #expect(history.isHidden && page.tableView.numberOfSections == 2)
    }

    @Test func unfoldedTablesReturnToOneListWithoutLosingDestinations() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        defer { page.tearDown() }
        page.applyHostEnvironment(.init(bottomSafeAreaInset: 80))
        page.configure(signedIn: false, hasAccounts: true, sidebar: false)
        page.view.frame = CGRect(x: 0, y: 0, width: 800, height: 580)
        page.layoutTables(division: CGRect(x: 390, y: 0, width: 20, height: 580))
        let other = try #require(page.view.subviews.compactMap { $0 as? UITableView }.first { $0 !== page.tableView })
        #expect(page.tableView.numberOfSections == 1)
        #expect(other.numberOfSections == 2)
        #expect(!other.isHidden && !other.scrollsToTop)
        #expect(other.contentInset.bottom == 80)
        #expect(page.tableView.tableHeaderView?.bounds.height == AppSpacing.xl)
        #expect(other.tableHeaderView?.bounds.height == AppSpacing.xl)
        page.view.frame.size.width = 350
        page.layoutTables(division: nil)
        #expect(other.isHidden)
        #expect(page.tableView.numberOfSections == 3)
        #expect(page.tableView.numberOfRows(inSection: 2) == 2)
        page.configure(signedIn: false, hasAccounts: true, sidebar: true)
        #expect(page.tableView.tableHeaderView == nil)
    }

    @Test func readableWidthResetsWhenReturningToCompactLayout() {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        defer { page.tearDown() }
        page.loadViewIfNeeded()
        for width: CGFloat in [900, 900, 350] {
            page.view.frame = CGRect(x: 0, y: 0, width: width, height: 700)
            page.viewDidLayoutSubviews()
            let expected = max(0, (width - ReadableWidth.form) / 2)
            #expect(page.tableView.frame.minX == expected)
            #expect(width - page.tableView.frame.maxX == expected)
        }
    }

    @Test func dividedMineSeparatesProfileAndHistory() throws {
        let safe = CGRect(x: 10, y: 0, width: 780, height: 580)
        let division = CGRect(x: 425, y: 0, width: 22, height: 580)
        let panes = try #require(MinePageController.panes(safe: safe, division: division, rtl: false))
        #expect(panes.primary.maxX == division.minX)
        #expect(panes.companion.minX == division.maxX)
        #expect(panes.primary.minY == 12)
        #expect(MinePageController.panes(safe: safe, division: division, rtl: true)?.primary == panes.companion)
        #expect(MinePageController.panes(safe: safe, division: nil, rtl: false) == nil)
        for loggedIn in [true, false] {
            let sections = MinePageController.sections(signedIn: loggedIn, hasAccounts: false,
                sidebar: false, accessible: false, historyCount: 3)
            let split = MinePageController.splitIndex(sections)
            #expect(sections[split].first == (loggedIn ? .history(0) : .shortcut(.downloads)))
        }
    }

    @Test func bottomInsetOnlyAddsMissingAccessoryHeight() {
        typealias Inset = CollectionBottomInset
        #expect(Inset.additional(required: 86, safeArea: 34, applied: 0) == 52)
        #expect(Inset.additional(required: 86, safeArea: 86, applied: 52) == 52)
        #expect(Inset.additional(required: 34, safeArea: 86, applied: 52) == 0)
        #expect(Inset.additional(required: 0, safeArea: 34, applied: 0) == 0)
        #expect(Inset.additional(required: .infinity, safeArea: 34, applied: 0) == 0)
    }

    @Test func historyMountRoutesLatestSourceOnce() throws {
        let session = MineHistorySession()
        var routes: [UUID] = []
        let frame = CGRect(x: 12, y: 40, width: 96, height: 54)
        session.prepare(frame: frame) { routes.append($0) }
        let first = try #require(session.source)
        session.prepare(frame: frame) { routes.append($0) }
        let latest = try #require(session.source)
        session.mounted(first.id)
        session.mounted(latest.id)
        session.mounted(latest.id)
        #expect(routes == [latest.id])
        #expect(session.source?.id == latest.id)
        #expect(session.source?.frame == frame)
    }

    @Test func historyMountCancelledOnTabExitAndTeardown() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        let session = MineHistorySession()
        page.historySession = session
        var count = 0
        session.prepare(frame: CGRect(x: 0, y: 0, width: 96, height: 54)) { _ in count += 1 }
        let first = try #require(session.source)
        page.applyHostEnvironment(.init(isTabSelected: false))
        page.applyHostEnvironment(.init(isTabSelected: true))
        session.mounted(first.id)
        session.prepare(frame: CGRect(x: 0, y: 0, width: 96, height: 54)) { _ in count += 1 }
        let second = try #require(session.source)
        page.tearDown()
        session.mounted(second.id)
        #expect(count == 0)
    }

    @Test("Signed-out users still have downloads and can reopen saved accounts")
    func signedOut() {
        let rows = MinePageController.sections(signedIn: false, hasAccounts: true, sidebar: false, accessible: false, historyCount: 6)
        #expect(rows == [[.destination(.login)], [.shortcut(.downloads)], [.destination(.accounts), .destination(.settings)]])
        let compact = MinePageController.sections(signedIn: false, hasAccounts: false, sidebar: true, accessible: false, historyCount: 0)
        #expect(compact == [[.destination(.login)], [.destination(.settings)]])
    }

    @Test("Recent history stops at three and sidebar shortcuts do not appear twice")
    func content() {
        let rows = MinePageController.sections(signedIn: true, hasAccounts: true, sidebar: false, accessible: false, historyCount: 9)
        #expect(rows == [[.profile, .stats], [.grid], [.history(0), .history(1), .history(2)],
                         [.destination(.accounts), .destination(.settings)], [.logout]])
        let wide = MinePageController.sections(signedIn: true, hasAccounts: true, sidebar: true, accessible: false, historyCount: 0)
        #expect(wide[1] == [.emptyHistory])
        #expect(!wide.flatMap { $0 }.contains(.grid))
        let large = MinePageController.sections(signedIn: true, hasAccounts: true, sidebar: false, accessible: true, historyCount: 0)
        #expect(large[1] == MineQuickAccessItem.allCases.map(MinePageController.Row.shortcut))
    }

    @Test("Native rows route to external destinations only while visible and selected")
    func routing() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        page.applyHostEnvironment(.init())
        let table = page.tableView
        var routes: [MineDestination] = []
        page.onDestination = { routes.append($0) }
        page.configure(signedIn: false, hasAccounts: true, sidebar: true)
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        page.tableView(table, didSelectRowAt: .init(row: 0, section: 0))
        page.tableView(table, didSelectRowAt: .init(row: 0, section: 1))
        page.tableView(table, didSelectRowAt: .init(row: 1, section: 1))
        #expect(routes == [.login, .accounts, .settings])
        #expect(page.refreshControl != nil && table.scrollsToTop)
        page.applyHostEnvironment(.init(isTabSelected: false, scrollToTopTick: 2))
        #expect(!table.scrollsToTop)
        let login = IndexPath(row: 0, section: 0)
        page.tableView(table, didSelectRowAt: login)
        page.beginAppearanceTransition(false, animated: false)
        page.endAppearanceTransition()
        page.applyHostEnvironment(.init())
        page.tableView(table, didSelectRowAt: login)
        page.tearDown()
        page.tableView(table, didSelectRowAt: login)
        #expect(routes == [.login, .accounts, .settings])
        #expect(page.onDestination == nil && !table.scrollsToTop)
    }

    @Test("Mine pushes native pages and stale completions cannot pop another destination")
    func nativeDestinations() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        defer { page.tearDown() }
        let nav = UINavigationController(rootViewController: page)
        nav.loadViewIfNeeded()
        page.configure(signedIn: false, hasAccounts: true, sidebar: true)
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        let table = page.tableView
        page.tableView(table, didSelectRowAt: .init(row: 0, section: 0))
        let login = try #require(nav.topViewController as? LoginPageController)
        let finish = try #require(login.onLogin)
        finish()
        #expect(nav.topViewController === page)
        page.tableView(table, didSelectRowAt: .init(row: 0, section: 1))
        let accounts = try #require(nav.topViewController as? AccountSwitcherController)
        finish()
        #expect(nav.topViewController === accounts)
        accounts.onSwitch?()
        #expect(nav.topViewController === page)
        page.tableView(table, didSelectRowAt: .init(row: 1, section: 1))
        let settings = try #require(nav.topViewController as? MinePageSettingsContainer)
        settings.loadViewIfNeeded()
        let hub = try #require(settings.children.first as? SettingsHubPageController)
        settings.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        for left: CGFloat in [0, 280, 380, 0] {
            settings.additionalSafeAreaInsets.left = left
            settings.view.setNeedsLayout()
            settings.view.layoutIfNeeded()
            let safe = settings.view.safeAreaLayoutGuide.layoutFrame
            if let panes = MinePageSettingsContainer.splitPanes(
                in: safe, division: settings.view.activeVerticalDivision,
                traitCollection: settings.traitCollection, rtl: false
            ) {
                #expect(settings.split)
                #expect(!settings.detailNav.view.isHidden)
                #expect(hub.view.frame.minX == panes.primary.minX)
                #expect(hub.view.frame.width == panes.primary.width)
                #expect(settings.detailNav.view.frame.minX == panes.companion.minX)
                #expect(settings.detailNav.view.frame.width == panes.companion.width)
            } else {
                #expect(!settings.split)
                #expect(hub.view.frame.midX == safe.midX)
                #expect(hub.view.frame.width == min(safe.width, ReadableWidth.form))
            }
        }
        settings.view.frame = CGRect(x: 0, y: 0, width: 600, height: 768)
        settings.additionalSafeAreaInsets.left = 0
        settings.view.setNeedsLayout()
        settings.view.layoutIfNeeded()
        let narrowSafe = settings.view.safeAreaLayoutGuide.layoutFrame
        #expect(!settings.split)
        #expect(hub.view.frame.midX == narrowSafe.midX)
        #expect(hub.view.frame.width == min(narrowSafe.width, ReadableWidth.form))
        #expect(settings.view.clipsToBounds)
        #expect(hub.view.backgroundColor == UIColor.systemGroupedBackground)
    }

    @Test("Logout is destructive only inside a confirmation anchored to the table, not a reusable cell")
    func logout() throws {
        let page = MinePageController(model: MineViewModel(), coordinator: AppCoordinator())
        page.applyHostEnvironment(.init(bottomSafeAreaInset: 80))
        page.configure(signedIn: true, hasAccounts: true, sidebar: true)
        let table = page.tableView
        let path = IndexPath(row: 0, section: 3)
        let alert = page.logoutDialog(at: path)
        #expect(alert.title == String(localized: "Sign out of current account?"))
        #expect(alert.preferredStyle == .actionSheet)
        #expect(alert.actions.map(\.style) == [.destructive, .cancel])
        #expect(alert.actions.first?.title == String(localized: "Logout"))
        if let anchor = alert.popoverPresentationController {
            #expect(anchor.sourceView === table)
            #expect(anchor.sourceRect == table.rectForRow(at: path))
        }
        #expect(table.adjustedContentInset.bottom >= 80)
        page.tearDown()
    }

    @Test("Edit belongs to the navigation owner and is retired on sign-out, tab change and teardown")
    func navigation() throws {
        let model = MineViewModel()
        let mid = Int(AuthManager.shared.dedeUserID ?? "") ?? 42
        let data = try JSONSerialization.data(withJSONObject: ["mid": mid, "name": "Alice", "face": ""])
        model.userInfo = try JSONDecoder().decode(UserInfo.self, from: data)
        let page = MinePageController(model: model, coordinator: AppCoordinator())
        let owner = UIViewController()
        let other = UIBarButtonItem()
        owner.navigationItem.rightBarButtonItem = other
        owner.addChild(page)
        owner.view.addSubview(page.view)
        page.didMove(toParent: owner)
        let navigation = UINavigationController(rootViewController: owner)
        navigation.loadViewIfNeeded()
        defer { page.tearDown() }
        page.configure(signedIn: true, hasAccounts: true, sidebar: false)
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        let first = try #require(owner.navigationItem.rightBarButtonItem)
        #expect(first.accessibilityLabel == String(localized: "Edit Profile"))
        #expect(owner.navigationItem.title == String(localized: "Mine"))
        #expect(owner.navigationItem.largeTitleDisplayMode == .never)
        #expect(page.navigationItem.rightBarButtonItem == nil)
        page.applyHostEnvironment(.init())
        #expect(owner.navigationItem.rightBarButtonItems == [first, other])
        page.applyHostEnvironment(.init(isTabSelected: false))
        #expect(!first.isEnabled && owner.navigationItem.rightBarButtonItems == [other])
        page.applyHostEnvironment(.init())
        let second = try #require(owner.navigationItem.rightBarButtonItem)
        #expect(second !== first && second !== other)
        page.configure(signedIn: false, hasAccounts: true, sidebar: false)
        #expect(!second.isEnabled && owner.navigationItem.rightBarButtonItems == [other])
        page.configure(signedIn: true, hasAccounts: true, sidebar: true)
        page.beginAppearanceTransition(false, animated: false)
        page.endAppearanceTransition()
        page.configure(signedIn: true, hasAccounts: true, sidebar: false)
        #expect(owner.navigationItem.rightBarButtonItems == [other])
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        #expect(owner.navigationItem.rightBarButtonItems?.count == 2)
        page.tearDown()
        #expect(owner.navigationItem.rightBarButtonItems == [other])
    }

    @Test("The stats row has two actions; the shortcut grid keeps route order")
    func controls() {
        var opened: [Route] = []
        let stats = MinePageContent.stats(nil) { opened.append($0) }
        for case let button as UIControl in stats.subviews { button.sendActions(for: .touchUpInside) }
        #expect(opened == [.following(mid: nil), .followers(mid: nil)])
        opened.removeAll()
        let shortcuts = MinePageContent.shortcuts { opened.append($0) }
        for case let button as UIButton in shortcuts.subviews { button.sendActions(for: .touchUpInside) }
        #expect(opened == MineQuickAccessItem.allCases.map(\.route))
    }
}
