import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native following and followers pages")
struct FollowingPageTests {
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
}
