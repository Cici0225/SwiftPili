import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Live area UIKit sheet")
struct LiveAreaPageTests {
    @Test func failedIconPreservesTileHeight() async throws {
        let grid = LiveAreaGridViewController()
        grid.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        let list = try #require(grid.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let item = UIKitLiveAreaGridItem(parentID: 1, areaID: 7, name: "Live", pic: "https://[", isSelected: false)
        grid.update(parentID: 1, parentName: "Area", isAllSelected: false, items: [item], isRegularWidth: false,
                    isAccessibilitySize: false, onSelectAll: {}, onSelectArea: { _ in })
        grid.view.layoutIfNeeded()
        let path = IndexPath(item: 0, section: 0)
        let initial = try #require(list.layoutAttributesForItem(at: path)?.frame.height)
        #expect(initial >= 86)
        for _ in 0..<5 { await Task.yield() }
        list.layoutIfNeeded()
        #expect(list.layoutAttributesForItem(at: path)?.frame.height == initial)
    }

    private let areas = [
        LiveParentArea(id: 1, name: "Music", list: [
            .init(id: 7, parentId: 1, name: "Live Jazz"),
            .init(id: 8, parentId: 1, name: "Rock"),
        ]),
        LiveParentArea(id: 2, name: "Games", list: [
            .init(id: 7, parentId: 2, name: "Live Chess"),
        ]),
    ]

    private func layout(_ page: LiveAreaPageController) {
        page.view.frame = CGRect(x: 0, y: 0, width: 820, height: 700)
        page.updateTraitsIfNeeded()
        page.view.layoutIfNeeded()
    }

    private func button(in view: UIView, named name: String) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityLabel == name { return button }
        for child in view.subviews {
            if let found = button(in: child, named: name) { return found }
        }
        return nil
    }

    @Test("Invalid initial parent falls back; pills only focus, and Done uses the latest dismissal")
    func compactSelection() throws {
        let page = LiveAreaPageController(initialParentID: 999)
        page.traitOverrides.horizontalSizeClass = .compact
        var choices: [LiveSection] = []
        var done = 0
        page.update(areas: areas, selectedSection: .recommended, onSelect: { choices.append($0) }, onDone: { done += 10 })
        layout(page)
        #expect(page.title == String(localized: "All Tags"))
        #expect(!page.navigationItem.hidesSearchBarWhenScrolling)
        #expect(page.navigationItem.preferredSearchBarPlacement == .stacked)
        let browser = try #require(page.view.subviews.compactMap { $0 as? UIStackView }.first)
        let pills = try #require(browser.arrangedSubviews.compactMap { $0 as? PillBarView<Int> }.first)
        let grid = try #require(page.children.compactMap { $0 as? LiveAreaGridViewController }.first)
        let collection = try #require(grid.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(!pills.isHidden && browser.axis == .vertical)
        #expect(collection.bounds.height > 0)
        #expect(collection.numberOfItems(inSection: 0) == 2)
        let games = try #require(button(in: pills, named: "Games"))
        games.sendActions(for: .touchUpInside)
        #expect(choices.isEmpty && done == 0)
        #expect(collection.numberOfItems(inSection: 0) == 1)

        page.update(areas: areas, selectedSection: .area(parentID: 2, areaID: 7, name: "Old name"),
                    onSelect: { choices.append($0) }, onDone: { done += 1 })
        layout(page)
        collection.layoutIfNeeded()
        let path = IndexPath(item: 0, section: 0)
        let cell = try #require(collection.cellForItem(at: path))
        #expect(cell.accessibilityTraits.contains(.selected))
        grid.collectionView(collection, didSelectItemAt: path)
        #expect(choices == [.area(parentID: 2, areaID: 7, name: "Live Chess")])
        #expect(done == 0)
        let action = try #require(page.navigationItem.leftBarButtonItem?.primaryAction)
        UIButton().sendAction(action)
        #expect(done == 1 && choices.count == 1)
    }

    @Test("Search spans children in catalog order, checks both IDs, and keeps focus through updates")
    func searchSelection() throws {
        let page = LiveAreaPageController(initialParentID: 2)
        var choices: [LiveSection] = []
        page.update(areas: areas, selectedSection: .area(parentID: 2, areaID: 7, name: "Old name"),
                    onSelect: { _ in Issue.record("Stale selection callback") }, onDone: {})
        layout(page)
        let search = try #require(page.navigationItem.searchController)
        #expect(search.searchBar.placeholder == String(localized: "Search categories"))
        let results = try #require(page.children.compactMap { $0 as? LiveAreaSearchTableViewController }.first)
        let table = try #require(results.view.subviews.compactMap { $0 as? UITableView }.first)
        search.searchBar.text = "  LIVE  "
        page.updateSearchResults(for: search)
        #expect(!results.view.isHidden && page.contentUnavailableConfiguration == nil)
        #expect(table.numberOfRows(inSection: 0) == 2)
        let first = IndexPath(row: 0, section: 0)
        let jazz = results.tableView(table, cellForRowAt: first)
        let chess = results.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0))
        #expect(jazz.accessibilityLabel == "Live Jazz, Music")
        #expect(!jazz.accessibilityTraits.contains(.selected))
        #expect(chess.accessibilityLabel == "Live Chess, Games")
        #expect(chess.accessibilityTraits.contains(.selected))

        let replacement = LiveParentArea(id: 2, name: "Games", list: [.init(id: 9, parentId: 2, name: "Chess")])
        page.update(areas: [areas[0], replacement], selectedSection: .follows,
                    onSelect: { choices.append($0) }, onDone: {})
        #expect(table.numberOfRows(inSection: 0) == 1)
        #expect(!results.tableView(table, cellForRowAt: first).accessibilityTraits.contains(.selected))
        search.searchBar.text = "   "
        page.updateSearchResults(for: search)
        #expect(results.view.isHidden && page.contentUnavailableConfiguration == nil)
        let grid = try #require(page.children.compactMap { $0 as? LiveAreaGridViewController }.first)
        let collection = try #require(grid.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(collection.numberOfItems(inSection: 0) == 1)
        #expect(choices.isEmpty)
        search.searchBar.text = "Jazz"
        page.updateSearchResults(for: search)
        results.tableView(table, didSelectRowAt: first)
        #expect(choices == [.area(parentID: 1, areaID: 7, name: "Live Jazz")])
    }

    @Test("An empty catalog takes precedence over search feedback; parent titles are not matches")
    func feedback() throws {
        let page = LiveAreaPageController()
        layout(page)
        let search = try #require(page.navigationItem.searchController)
        search.searchBar.text = "Music"
        page.updateSearchResults(for: search)
        let empty = try #require(page.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        #expect(empty.text == String(localized: "No Categories"))
        #expect(empty.secondaryText == String(localized: "Could not load the live category list."))
        page.update(areas: areas, selectedSection: .recommended, onSelect: { _ in }, onDone: {})
        let noMatches = try #require(page.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        #expect(noMatches.text != empty.text)
        search.searchBar.text = "Rock"
        page.updateSearchResults(for: search)
        #expect(page.contentUnavailableConfiguration == nil)
    }

    @Test("Wide layouts use the sidebar; accessibility restores pills and the same parent's All action")
    func adaptiveLayout() throws {
        let page = LiveAreaPageController()
        page.traitOverrides.horizontalSizeClass = .regular
        page.traitOverrides.preferredContentSizeCategory = .large
        var choices: [LiveSection] = []
        page.update(areas: areas, selectedSection: .area(parentID: 2, areaID: 0, name: "Games"),
                    onSelect: { choices.append($0) }, onDone: {})
        layout(page)
        let sidebar = try #require(page.children.compactMap { $0 as? LiveAreaSidebarViewController }.first)
        let table = try #require(sidebar.view.subviews.compactMap { $0 as? UITableView }.first)
        #expect(!sidebar.view.isHidden && sidebar.view.bounds.width == 212)
        sidebar.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        #expect(choices.isEmpty)
        page.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
        layout(page)
        #expect(sidebar.view.isHidden)
        let games = try #require(button(in: page.view, named: "Games"))
        #expect(games.accessibilityTraits.contains(.selected))
        let grid = try #require(page.children.compactMap { $0 as? LiveAreaGridViewController }.first)
        let all = try #require(button(in: grid.view, named: String(localized: "All of \(areas[1].name)")))
        #expect(all.accessibilityTraits.contains(.selected))
        all.sendActions(for: .touchUpInside)
        #expect(choices == [.area(parentID: 2, areaID: 0, name: "Games")])
    }
}
