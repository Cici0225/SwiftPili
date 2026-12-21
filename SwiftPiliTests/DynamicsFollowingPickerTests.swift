import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Dynamics following picker", .serialized)
struct DynamicsFollowingPickerTests {
	private typealias State = DynamicsFollowingPickerState

	private func person(_ mid: Int, _ name: String) -> DynamicFollowingPerson {
		DynamicFollowingPerson(followingItem: .init(mid: mid, uname: name, face: "", sign: nil, attribute: nil))
	}

	private func controller(_ state: State, category: UIContentSizeCategory = .large) -> DynamicsFollowingPickerController {
		let picker = DynamicsFollowingPickerController(style: .insetGrouped)
		picker.traitOverrides.preferredContentSizeCategory = category
		picker.apply(state)
		picker.loadViewIfNeeded()
		return picker
	}

	@Test("Initial placeholders, empty pages and interrupted requests have distinct actions")
	func pageStates() {
		var page = State.Page(isLoading: true)
		#expect(page.status(recent: false, searching: false) == .skeleton)
		page.isLoading = false
		#expect(page.status(recent: true, searching: false)?.action == String(localized: "Retry"))
		page.hasLoaded = true
		#expect(page.status(recent: false, searching: false) == .empty)
		#expect(page.status(recent: true, searching: false) == .message(String(localized: "No recent updates"), action: nil))
		page.hasMore = true
		#expect(page.status(recent: true, searching: false)?.action == String(localized: "Load More Updates"))
		#expect(page.status(recent: false, searching: true) == .message(
			String(localized: "No matches in loaded people."), action: String(localized: "Load More Following")
		))
		page.people = [person(11, "A")]
		page.isLoading = true
		#expect(page.status(recent: false, searching: false) == .progress)
	}

	@Test("Search survives catalog updates, matches names and MIDs, and never drains pages")
	func searchAndAppend() throws {
		var state = State(recent: .init(hasLoaded: true), following: .init(
			people: [person(11, "Alpha"), person(22, "Beta")], hasLoaded: true, hasMore: true
		), selectedMID: 22)
		let picker = controller(state)
		let table = try #require(picker.tableView)
		let search = try #require(picker.navigationItem.searchController)
		var loads = 0
		picker.onLoadFollowing = { loads += 1 }
		func searchFor(_ text: String) {
			search.searchBar.text = text
			picker.updateSearchResults(for: search)
		}
		let first = IndexPath(row: 0, section: 2)
		searchFor("  BETA\n")
		let match = picker.tableView(table, cellForRowAt: first)
		#expect(match.accessibilityLabel == "Beta")
		#expect(match.accessoryType == .checkmark)
		picker.tableView(table, willDisplay: match, forRowAt: first)
		#expect(loads == 0)
		searchFor("33")
		#expect(picker.tableView(table, numberOfRowsInSection: 2) == 1)
		picker.tableView(table, didSelectRowAt: first)
		#expect(loads == 1)
		state.following.people.append(person(33, "Gamma"))
		picker.apply(state)
		#expect(picker.tableView(table, cellForRowAt: first).accessibilityLabel == "Gamma")
		#expect(picker.tableView(table, numberOfRowsInSection: 2) == 2)
		searchFor(" ")
		#expect(picker.tableView(table, numberOfRowsInSection: 2) == 4)
	}

	@Test("Only a new visible tail auto-loads; failures require explicit retry on the right list")
	func paginationAndRetry() throws {
		var state = State(recent: .init(failure: "recent error"), following: .init(
			people: [person(10, "First")], hasLoaded: true, hasMore: true
		), selectedMID: nil)
		let picker = controller(state)
		let table = try #require(picker.tableView)
		var requests: [String] = []
		picker.onLoadRecent = { requests.append("recent") }
		picker.onLoadFollowing = { requests.append("following") }
		let first = IndexPath(row: 0, section: 2)
		let second = IndexPath(row: 1, section: 2)
		let cell = UITableViewCell()
		picker.tableView(table, willDisplay: cell, forRowAt: first)
		picker.tableView(table, willDisplay: cell, forRowAt: first)
		#expect(requests == ["following"])
		state.following.people.append(person(20, "Second"))
		state.following.isLoading = true
		picker.apply(state)
		picker.tableView(table, willDisplay: cell, forRowAt: second)
		state.following.isLoading = false
		picker.apply(state)
		picker.tableView(table, willDisplay: cell, forRowAt: second)
		#expect(requests == ["following", "following"])
		state.following.failure = "following error"
		picker.apply(state)
		picker.tableView(table, willDisplay: cell, forRowAt: second)
		let retry = IndexPath(row: 2, section: 2)
		#expect(picker.tableView(table, cellForRowAt: retry).accessibilityValue == "following error")
		picker.tableView(table, didSelectRowAt: IndexPath(row: 0, section: 1))
		picker.tableView(table, didSelectRowAt: retry)
		#expect(requests == ["following", "following", "recent", "following"])
	}

	@Test("Recent rail only retries actionable tails and selects the current person")
	func recentActions() throws {
		let rail = DynamicsFollowingPickerRecentCell(style: .default, reuseIdentifier: nil)
		let collection = try #require(rail.contentView.subviews.compactMap { $0 as? UICollectionView }.first)
		let tail = IndexPath(item: 1, section: 0)
		var retries = 0
		var selected: [Int] = []
		rail.onLoad = { retries += 1 }
		rail.onSelect = { selected.append($0) }
		let people = [person(21, "Original")]
		rail.configure(people: people, selectedMID: 21, status: .progress, traits: rail.traitCollection)
		rail.collectionView(collection, didSelectItemAt: tail)
		#expect(retries == 0)
		rail.configure(people: people, selectedMID: 21, status: .retry("error"), traits: rail.traitCollection)
		rail.collectionView(collection, didSelectItemAt: tail)
		#expect(retries == 1)
		#expect(selected.isEmpty)
		rail.configure(people: people + [person(22, "Added")], selectedMID: nil, status: nil, traits: rail.traitCollection)
		rail.collectionView(collection, didSelectItemAt: tail)
		#expect(selected == [22])
		#expect(retries == 1)
	}

	@Test("Accessibility sizes omit the rail; selection emits the MID once before dismissing")
	func accessibleSelection() throws {
		let page = State.Page(people: [person(72, "Name")], hasLoaded: true)
		let picker = controller(State(recent: page, following: page, selectedMID: 72), category: .accessibilityExtraLarge)
		let table = try #require(picker.tableView)
		#expect(picker.numberOfSections(in: table) == 2)
		let row = IndexPath(row: 0, section: 1)
		let cell = picker.tableView(table, cellForRowAt: row)
		#expect(cell.accessibilityTraits.contains(.selected))
		#expect(cell.accessibilityTraits.contains(.button))
		var events: [String] = []
		picker.onSelect = { events.append("select:\($0 ?? -1)") }
		picker.onClose = { events.append("close") }
		picker.tableView(table, didSelectRowAt: row)
		picker.tableView(table, didSelectRowAt: row)
		#expect(events == ["select:72", "close"])
	}

	@Test("All emits nil; Done and VoiceOver escape only dismiss")
	func allAndCancel() throws {
		let state = State(recent: .init(), following: .init(), selectedMID: nil)
		var selections: [Int?] = []
		var closes = 0
		for action in 0..<3 {
			let picker = controller(state)
			picker.onSelect = { selections.append($0) }
			picker.onClose = { closes += 1 }
			switch action {
			case 0:
				let table = try #require(picker.tableView)
				let all = IndexPath(row: 0, section: 0)
				#expect(picker.tableView(table, cellForRowAt: all).accessoryType == .checkmark)
				picker.tableView(table, didSelectRowAt: all)
			case 1:
				let done = try #require(picker.navigationItem.leftBarButtonItem)
				let selector = try #require(done.action)
				UIApplication.shared.sendAction(selector, to: done.target, from: done, for: nil)
			default:
				#expect(picker.accessibilityPerformEscape())
			}
		}
		#expect(selections == [nil])
		#expect(closes == 3)
	}

	@Test("Reconfiguring a reused person cell clears the old selection and updates a same-MID name")
	func reconfigurePerson() {
		let cell = DynamicsFollowingPickerPersonCell(style: .default, reuseIdentifier: "person")
		cell.configure(person: person(42, "Before"), selected: true, traits: cell.traitCollection)
		#expect(cell.accessibilityValue == String(localized: "Selected"))
		cell.prepareForReuse()
		cell.configure(person: person(42, "After"), selected: false, traits: cell.traitCollection)
		#expect(cell.accessibilityLabel == "After")
		// UITableViewCell may synthesize an empty string after the explicit value is cleared.
		#expect((cell.accessibilityValue ?? "").isEmpty)
		#expect(!cell.accessibilityTraits.contains(.selected))
		#expect(cell.accessoryType == .none)
	}

	@Test("UP sort orders sort updates, activity, unread, and names and persist cleanly")
	func upSortOrdersAndMenu() throws {
		let suiteName = "com.swiftpili.tests.dynamicsUpSort.\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suiteName))
		defer { defaults.removePersistentDomain(forName: suiteName) }

		#expect(DynamicsUpSortOrder.load(from: defaults) == .updatesFirst)
		DynamicsUpSortOrder.unreadFirst.save(to: defaults)
		#expect(DynamicsUpSortOrder.load(from: defaults) == .unreadFirst)

		let a = DynamicFollowingPerson(updateItem: try JSONDecoder().decode(
			DynamicUpItem.self, from: Data(#"{"mid":1,"uname":"Charlie","has_update":false}"#.utf8)
		))
		let b = DynamicFollowingPerson(updateItem: try JSONDecoder().decode(
			DynamicUpItem.self, from: Data(#"{"mid":2,"uname":"Alpha","has_update":true}"#.utf8)
		))
		let c = DynamicFollowingPerson(updateItem: try JSONDecoder().decode(
			DynamicUpItem.self, from: Data(#"{"mid":3,"uname":"Bravo","has_update":true}"#.utf8)
		))
		let input = [a, b, c]

		#expect(DynamicsUpSortOrder.recentActivity.sorted(input).map(\.mid) == [1, 2, 3])
		#expect(DynamicsUpSortOrder.updatesFirst.sorted(input).map(\.mid) == [2, 3, 1])
		#expect(DynamicsUpSortOrder.unreadFirst.sorted(input, viewedMIDs: [2]).map(\.mid) == [3, 2, 1])
		#expect(DynamicsUpSortOrder.byName.sorted(input).map(\.mid) == [2, 3, 1])

		let picker = controller(State(recent: .init(people: input, hasLoaded: true), following: .init(), selectedMID: nil, sortOrder: .byName))
		let sortItem = try #require(picker.navigationItem.rightBarButtonItem)
		let menu = try #require(sortItem.menu)
		#expect(menu.children.count == DynamicsUpSortOrder.allCases.count)
	}
}
