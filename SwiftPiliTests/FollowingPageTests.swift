import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native following and followers pages")
struct FollowingPageTests {
	@Test func widePeopleListRespectsWindowSizeAndAccessibleText() {
		let page = FollowingCollectionViewController()
		page.traitOverrides.horizontalSizeClass = .regular
		page.traitOverrides.verticalSizeClass = .regular
		func layout(_ width: CGFloat) -> LibraryRowDivision {
			FollowingCollectionViewController.rowLayout(
				safe: CGRect(x: 0, y: 0, width: width, height: 980), traits: page.traitCollection, division: nil)
		}
		#expect(layout(640).columns != 2)
		#expect((layout(834).columns == 2) == (page.traitCollection.userInterfaceIdiom == .pad))
		page.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
		#expect(layout(1024).columns != 2)
		#expect(layout(1024).frame.width == ReadableWidth.feed)
	}

	@Test("First rows fade in over skeletons while later row updates stay instant")
	func firstRowsRevealFade() {
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		let feed = FollowingCollectionViewController()
		window.rootViewController = feed
		window.isHidden = false
		defer { window.isHidden = true }
		func row(_ mid: Int) -> FollowingRowData {
			FollowingRowData(mid: mid, uname: "u\(mid)", face: "", sign: nil, isFollowing: false,
							 isFollowBusy: false, showsGroupButton: false)
		}
		func show(_ rows: [FollowingRowData]) {
			feed.update(FollowingCollectionConfig(
				rows: rows, placeholderCount: rows.isEmpty ? 6 : 0, placeholderLabel: "",
				footerState: .none, paginationGeneration: 0, onNearEndAppear: {}, onFooterAction: {},
				onSelectUser: { _ in }, onGroupTap: { _ in }, onFollowTap: { _ in }
			))
		}
		func hasRevealFade() -> Bool {
			let layer = feed.collectionView.layer
			return layer.animationKeys()?.contains { layer.animation(forKey: $0) is CATransition } == true
		}

		show([])
		#expect(!hasRevealFade())
		show([row(1), row(2)])
		#expect(hasRevealFade() == !UIAccessibility.isReduceMotionEnabled)
		feed.collectionView.layer.removeAllAnimations()
		show([row(1), row(2), row(3)])
		#expect(!hasRevealFade())
	}

	@Test("Follow controls share localized titles and symbols across presentations")
	func followAppearance() throws {
		let traits = UITraitCollection(preferredContentSizeCategory: .large)
		for mode in [FollowButtonStyle.Presentation.capsule, .inline, .immersive] {
			let idle = FollowButtonStyle(following: false, traits: traits, accent: .systemBlue, presentation: mode)
			let active = FollowButtonStyle(following: true, traits: traits, accent: .systemBlue, presentation: mode)
			#expect(idle.title == String(localized: "Follow"))
			#expect(active.title == String(localized: "Following"))
			let plus = try #require(idle.configuration.image)
			let check = try #require(active.configuration.image)
			#expect(plus != check)
			#expect(idle.insets == active.insets)
			#expect(idle.background == (mode == .inline ? UIColor.clear : UIColor.systemBlue))
			#expect(active.background != UIColor.systemBlue)
		}
	}

	@Test("The page owns search, forwards refresh and releases only its own navigation items")
	func searchLifecycle() throws {
		let model = FollowingListViewModel(mode: .followers, mid: 123)
		let page = FollowingPageController(model: model, coordinator: AppCoordinator())
		let navigation = UINavigationController(rootViewController: page)
		navigation.loadViewIfNeeded()
		page.applyHostEnvironment(.init())
		let search = try #require(page.navigationItem.searchController?.searchBar)
		let feed = try #require(page.children.first as? FollowingCollectionViewController)
		#expect(feed.collectionView.refreshControl != nil)
		#expect(feed.collectionView.numberOfItems(inSection: 0) == 6)
		#expect(page.navigationItem.title == String(localized: "Followers"))
		#expect(page.navigationItem.rightBarButtonItems?.isEmpty != false)
		page.searchBar(search, textDidChange: "  test  ")
		#expect(model.trimmedSearchQuery == "test")
		#expect(!model.usesRemoteSearch)
		page.applyHostEnvironment(.init(bottomSafeAreaInset: 34))
		#expect(page.navigationItem.searchController?.searchBar === search)
		page.searchBarCancelButtonClicked(search)
		#expect(model.searchQuery.isEmpty)
		let replacement = UISearchController(searchResultsController: nil)
		page.navigationItem.searchController = replacement
		page.tearDown()
		#expect(page.navigationItem.searchController === replacement)
		#expect(search.delegate == nil)
		#expect(page.children.isEmpty)
		#expect(!model.isCurrentSession)
		model.handleSearchQueryChange("stale")
		model.requestMore()
		#expect(model.searchQuery.isEmpty && !model.isLoading)
	}

	@Test("Privacy, filtering, placeholders and pagination use distinct feedback")
	func feedback() throws {
		for mode in [FollowingListViewModel.Mode.following, .followers] {
			let state = LibraryPageState.people(mode: mode, hasRows: false, initial: false,
											   query: "q", failure: .privacy, footer: .none)
			var retried = false
			let config = try #require(state.configuration(traits: UITraitCollection()) { retried = true })
			#expect(config.secondaryText == mode.privacyMessage)
			let retry = try #require(config.buttonProperties.primaryAction)
			UIButton().sendAction(retry)
			#expect(retried)
			#expect(LibraryPageState.people(mode: mode, hasRows: false, initial: true, query: "q",
											failure: nil, footer: .none) == .skeletons(6))
			#expect(LibraryPageState.people(mode: mode, hasRows: false, initial: false, query: "q",
											failure: nil, footer: .none) == .noResults("q"))
			#expect(LibraryPageState.people(mode: mode, hasRows: false, initial: false, query: "",
											failure: nil, footer: .none) == .peopleEmpty(mode))
			let footer = MineFeedFooterState.error(message: "failed", retryTitle: "Retry")
			#expect(LibraryPageState.people(mode: mode, hasRows: true, initial: false, query: "",
											failure: .other("failed"), footer: footer) == .content(footer))
		}
	}

	@Test("Management keeps built-ins separate and always offers creation")
	func groupRows() throws {
		let tags = [-10, 0, 7].map { RelationTag(tagid: $0, name: nil, count: 1) }
		let custom = FollowingListViewModel.customGroups(from: tags)
		let sections = FollowGroupController.managementRows(custom: custom, builtIn: Array(tags.prefix(2)))
		#expect(sections.map(\.count) == [2, 2])
		guard case .group(let tag) = sections[0][0], case .create = sections[0][1] else {
			Issue.record("Missing custom group or create row")
			return
		}
		#expect(tag.tagid == 7)
		#expect(FollowingListViewModel.tagDisplayName(tags[0]) == String(localized: "Special Follow"))
		#expect(FollowingListViewModel.tagDisplayName(tags[1]) == String(localized: "Default Group"))
		let empty = FollowGroupController.managementRows(custom: [], builtIn: [])
		guard case .empty = empty[0][0], case .create = empty[0][1] else {
			Issue.record("Missing empty state or create row")
			return
		}
	}

	@Test("The group bar holds its height before groups arrive, so the list does not move down")
	func groupBarReservesHeight() throws {
		let model = FollowingListViewModel(mode: .following, mid: 123)
		let page = FollowingPageController(model: model, coordinator: AppCoordinator())
		page.loadViewIfNeeded()
		defer { page.tearDown() }
		page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
		let feed = try #require(page.children.first as? FollowingCollectionViewController)
		page.configureGroups(supported: true, tags: [])
		page.view.layoutIfNeeded()
		let top = feed.view.frame.minY
		#expect(top > 0)
		page.configureGroups(supported: true, tags: [-10, 0, 7].map { RelationTag(tagid: $0, name: nil, count: 1) })
		page.view.layoutIfNeeded()
		#expect(feed.view.frame.minY == top)
		page.configureGroups(supported: false, tags: [])
		page.view.layoutIfNeeded()
		#expect(feed.view.frame.minY == 0)
	}
	@Test func followingMenuAndDirectFollowDoNotLeakAcrossReuse() throws {
		let cell = UIKitUserRowCell(frame: CGRect(x: 0, y: 0, width: 360, height: 84))
		var actions: [String] = []
		func show(_ name: String, following: Bool, groups: Bool, busy: Bool = false) {
			cell.configure(.init(title: name, subtitle: "记录城市街巷与老建筑", avatarURL: nil, avatarSize: 52,
				horizontalPadding: 16, verticalPadding: 12,
				accessory: .followControls(showsGroupButton: groups, isFollowing: following, isFollowBusy: busy,
										   onGroupTap: { actions.append("group " + name) },
										   onFollowTap: { actions.append("follow " + name) })))
			cell.layoutIfNeeded()
		}
		show("山间摄影", following: true, groups: true)
		let stack = try #require(cell.contentView.subviews.compactMap { $0 as? UIStackView }.first)
		let buttons = stack.arrangedSubviews.compactMap { $0 as? UIButton }
		let more = try #require(buttons.first { $0.menu != nil })
		let items = try #require(more.menu?.children.compactMap { $0 as? UIAction })
		#expect(items.map(\.title) == [String(localized: "Manage Groups"), String(localized: "Unfollow")])
		#expect(items.last?.attributes.contains(.destructive) == true)
		Attachment.record(UIGraphicsImageRenderer(bounds: cell.bounds).pngData {
			cell.layer.render(in: $0.cgContext)
		}, named: "Following.png")
		UIButton().sendAction(try #require(items.first))
		show("山间摄影", following: true, groups: false, busy: true)
		#expect(!more.isEnabled && more.menu?.children.count == 1)
		cell.prepareForReuse()
		show("Luna", following: false, groups: false)
		#expect(more.menu == nil && more.isHidden)
		let follow = try #require(buttons.first { !$0.isHidden })
		follow.sendActions(for: .touchUpInside)
		#expect(actions == ["group 山间摄影", "follow Luna"])
	}

}
