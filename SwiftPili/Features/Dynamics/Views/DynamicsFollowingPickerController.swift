import UIKit

struct DynamicsFollowingPickerState: Equatable {
    struct Page: Equatable {
        var people: [DynamicFollowingPerson] = []
        var isLoading = false
        var hasLoaded = false
        var hasMore = false
        var failure: String?

        func filtered(by query: String) -> Self {
            guard !query.isEmpty else { return self }
            var page = self
            page.people = people.filter {
                $0.displayName.localizedStandardContains(query) || String($0.mid).contains(query)
            }
            return page
        }

        func status(recent: Bool, searching: Bool) -> Status? {
            if isLoading { return people.isEmpty ? .skeleton : .progress }
            if failure != nil || !hasLoaded {
                return .retry(failure)
            }
            let more = recent ? String(localized: "Load More Updates") : String(localized: "Load More Following")
            if people.isEmpty {
                if searching {
                    return .message(String(localized: "No matches in loaded people."), action: hasMore ? more : nil)
                }
                if recent { return .message(String(localized: "No recent updates"), action: hasMore ? more : nil) }
                if !hasMore { return .empty }
            }
            return hasMore ? .message(nil, action: more) : nil
        }
    }

    enum Status: Equatable {
        case skeleton, progress, empty
        case retry(String?)
        case message(String?, action: String?)

        var action: String? {
            switch self {
            case .retry: String(localized: "Retry")
            case .message(_, let action): action
            default: nil
            }
        }
    }

    var recent: Page
    var following: Page
    var selectedMID: Int?
}

extension DynamicsFollowingPickerState {
    @MainActor
    init(catalog: DynamicsFollowingPeopleCatalog, selectedMID: Int?) {
        recent = Page(people: catalog.recentPeople, isLoading: catalog.isLoadingRecent,
                      hasLoaded: catalog.recentHasLoaded, hasMore: catalog.recentHasMore,
                      failure: catalog.recentFailure)
        following = Page(people: catalog.followingPeople, isLoading: catalog.isLoadingFollowing,
                         hasLoaded: catalog.followingHasLoaded, hasMore: catalog.followingHasMore,
                         failure: catalog.followingFailure)
        self.selectedMID = selectedMID
    }
}

final class DynamicsFollowingPickerController: UITableViewController, UISearchResultsUpdating {
    typealias State = DynamicsFollowingPickerState
    var onLoadRecent: () -> Void = {}
    var onLoadFollowing: () -> Void = {}
    var onSelect: (Int?) -> Void = { _ in }
    var onClose: () -> Void = {}

    private var state = State(recent: .init(), following: .init(), selectedMID: nil)
    private var recent = State.Page()
    private var following = State.Page()
    private var query = ""
    private var lastAutoLoadMID: Int?
    private var finished = false
    private var recentTask: Task<Void, Never>?
    private var followingTask: Task<Void, Never>?

    func load(catalog: DynamicsFollowingPeopleCatalog) {
        recentTask = Task { await catalog.loadRecentPeopleIfNeeded() }
        followingTask = Task { await catalog.loadFollowingPeopleIfNeeded() }
        onLoadRecent = { [weak self] in
            guard let self, !finished, !catalog.isLoadingRecent else { return }
            recentTask = Task { await catalog.loadMoreRecentPeople() }
        }
        onLoadFollowing = { [weak self] in
            guard let self, !finished, !catalog.isLoadingFollowing else { return }
            followingTask = Task { await catalog.loadMoreFollowingPeople() }
        }
    }

    func stopLoading() {
        finished = true
        recentTask?.cancel()
        followingTask?.cancel()
        onLoadRecent = {}
        onLoadFollowing = {}
        onSelect = { _ in }
        onClose = {}
    }
    private let recentCell = DynamicsFollowingPickerRecentCell(style: .default, reuseIdentifier: nil)
    private var showsRecent: Bool { !traitCollection.preferredContentSizeCategory.isAccessibilityCategory }
    private var followingSection: Int { showsRecent ? 2 : 1 }
    private var followingStatus: State.Status? { following.status(recent: false, searching: !query.isEmpty) }
    private var recentStatus: State.Status? { recent.status(recent: true, searching: !query.isEmpty) }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Choose Following Person")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close, target: self, action: #selector(close)
        )
        let search = UISearchController(searchResultsController: nil)
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Search following")
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        definesPresentationContext = true
        tableView.keyboardDismissMode = .interactive
        tableView.estimatedRowHeight = 76
        tableView.register(DynamicsFollowingPickerPersonCell.self, forCellReuseIdentifier: "person")
        recentCell.onSelect = { [weak self] in self?.select($0) }
        recentCell.onLoad = { [weak self] in self?.onLoadRecent() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (self: DynamicsFollowingPickerController, _) in
            self.tableView.reloadData()
        }
    }

    func apply(_ next: State) {
        guard next != state else { return }
        if next.following.people.last?.mid != state.following.people.last?.mid { lastAutoLoadMID = nil }
        state = next
        refresh()
    }

    func updateSearchResults(for searchController: UISearchController) {
        let field = searchController.searchBar.searchTextField
        guard field.markedTextRange == nil else { return }
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        query = text
        recentCell.resetScrollPosition()
        refresh()
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: false)
    }

    private func refresh() {
        recent = state.recent.filtered(by: query)
        following = state.following.filtered(by: query)
        if isViewLoaded { tableView.reloadData() }
    }

    @objc private func close() {
        guard !finished else { return }
        finished = true
        navigationItem.searchController?.isActive = false
        onClose()
    }

    private func select(_ mid: Int?) {
        guard !finished else { return }
        onSelect(mid)
        close()
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    override func numberOfSections(in tableView: UITableView) -> Int { followingSection + 1 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section != 0 else { return nil }
        return section == followingSection ? String(localized: "All Following") : String(localized: "Recent Updates")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard section == followingSection else { return 1 }
        return following.people.count + (followingStatus == nil ? 0 : 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section != 0, indexPath.section != followingSection {
            if recent.people.isEmpty, let status = recentStatus {
                return DynamicsFollowingPickerCells.status(status, recent: true, traits: traitCollection)
            }
            recentCell.configure(people: recent.people, selectedMID: state.selectedMID,
                                 status: recentStatus, traits: traitCollection)
            return recentCell
        }
        if indexPath.section == followingSection, indexPath.row == following.people.count, let followingStatus {
            return DynamicsFollowingPickerCells.status(followingStatus, recent: false, traits: traitCollection)
        }
        let dequeued = tableView.dequeueReusableCell(withIdentifier: "person", for: indexPath)
        guard let cell = dequeued as? DynamicsFollowingPickerPersonCell,
              indexPath.section == 0 || following.people.indices.contains(indexPath.row) else { return dequeued }
        let person = indexPath.section == 0 ? nil : following.people[indexPath.row]
        cell.configure(person: person, selected: person?.mid == state.selectedMID, traits: traitCollection)
        return cell
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        // A filtered last match need not be the catalog tail. Never drain pages for a sparse search.
        guard !finished, query.isEmpty, indexPath.section == followingSection,
              indexPath.row == following.people.count - 1, let mid = following.people.last?.mid,
              following.hasMore, !following.isLoading, following.failure == nil,
              lastAutoLoadMID != mid else { return }
        lastAutoLoadMID = mid
        onLoadFollowing()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        if indexPath.section == 0 {
            select(nil)
        } else if indexPath.section == followingSection {
            if following.people.indices.contains(indexPath.row) {
                select(following.people[indexPath.row].mid)
            } else if followingStatus?.action != nil {
                onLoadFollowing()
            }
        } else if recent.people.isEmpty, recentStatus?.action != nil {
            onLoadRecent()
        }
    }
}
