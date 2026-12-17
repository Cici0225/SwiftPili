import UIKit

@MainActor
final class UserSpaceCollectionsController: UITableViewController {
    var onRefresh: (@MainActor () async -> Void)?
    var onClose: (() -> Void)?
    var onOpenVideo: ((VideoRouteTarget) -> Void)?
    var fetchArchives: UserSpaceCollectionsDetailController.Fetch = { collection, page in
        try await UserAPI.getCollectionArchives(collection: collection, pn: page, ps: 30)
    }

    private var ownerName = ""
    private var collections: [UserSpaceCollection] = []
    private var isLoading = false
    private weak var detail: UserSpaceCollectionsDetailController?
    private(set) var refreshTask: Task<Void, Never>?

    func loadInitial(page: UserSpacePage) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            defer { self?.refreshTask = nil }
            guard !Task.isCancelled, page.isCurrent else { return }
            await page.viewModel.loadCollectionsIfNeeded(mid: page.mid)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Collections & Series")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Close")) {
            [weak self] _ in self?.onClose?()
        })
        tableView.backgroundColor = .systemBackground
        tableView.register(UserSpaceCollectionsCell.self, forCellReuseIdentifier: UserSpaceCollectionsCell.collectionID)
        render()
    }

    func update(ownerName: String, collections: [UserSpaceCollection], isLoading: Bool) {
        self.ownerName = ownerName
        detail?.ownerName = ownerName
        let rowsChanged = self.collections != collections
        let feedbackChanged = collections.isEmpty && self.isLoading != isLoading
        self.collections = collections
        self.isLoading = isLoading
        if isViewLoaded, rowsChanged || feedbackChanged { render() }
    }

    private func render() {
        if collections.isEmpty {
            refreshControl = nil
            if isLoading {
                contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
            } else {
                var empty = UIContentUnavailableConfiguration.empty()
                empty.text = String(localized: "No Collections")
                empty.image = UIImage(systemName: "rectangle.stack.badge.play")
                empty.secondaryText = String(localized: "This creator has no public collections or series.")
                contentUnavailableConfiguration = empty
            }
        } else {
            contentUnavailableConfiguration = nil
            if refreshControl == nil {
                let control = UIRefreshControl()
                control.addTarget(self, action: #selector(refreshList), for: .valueChanged)
                refreshControl = control
            }
        }
        tableView.reloadData()
    }

    @objc private func refreshList() {
        guard refreshTask == nil else { return }
        guard let onRefresh, !isLoading else {
            refreshControl?.endRefreshing()
            return
        }
        refreshTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await onRefresh()
            self?.refreshControl?.endRefreshing()
            self?.refreshTask = nil
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        collections.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: UserSpaceCollectionsCell.collectionID, for: indexPath)
        (cell as? UserSpaceCollectionsCell)?.configure(collections[indexPath.row])
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard collections.indices.contains(indexPath.row), navigationController?.topViewController === self else { return }
        let child = UserSpaceCollectionsDetailController(
            collection: collections[indexPath.row], ownerName: ownerName, fetch: fetchArchives
        ) { [weak self] target in
            self?.onOpenVideo?(target)
        }
        detail = child
        navigationController?.pushViewController(child, animated: true)
    }

    func tearDown() {
        refreshTask?.cancel()
        refreshTask = nil
        detail?.cancelLoading()
        onRefresh = nil
        onClose = nil
        onOpenVideo = nil
    }
}

@MainActor
final class UserSpaceCollectionsDetailController: UITableViewController {
    typealias Fetch = @MainActor (UserSpaceCollection, Int) async throws -> (items: [UserSpaceCollectionArchive], total: Int)

    private let collection: UserSpaceCollection
    private let fetch: Fetch
    private let openVideo: (VideoRouteTarget) -> Void
    var ownerName: String
    private var nextPage = 1
    private var hasMore = true
    private(set) var archives: [UserSpaceCollectionArchive] = []
    private(set) var loadTask: Task<Void, Never>?

    init(collection: UserSpaceCollection, ownerName: String, fetch: @escaping Fetch,
         openVideo: @escaping (VideoRouteTarget) -> Void) {
        self.collection = collection
        self.ownerName = ownerName
        self.fetch = fetch
        self.openVideo = openVideo
        super.init(style: .plain)
        title = collection.name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.backgroundColor = .systemBackground
        tableView.register(UserSpaceCollectionsCell.self, forCellReuseIdentifier: UserSpaceCollectionsCell.archiveID)
        loadNextPage()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { cancelLoading() }
    }

    func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        archives.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: UserSpaceCollectionsCell.archiveID, for: indexPath)
        (cell as? UserSpaceCollectionsCell)?.configure(archives[indexPath.row])
        return cell
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if indexPath.row == archives.count - 1 { loadNextPage() }
    }

    func loadNextPage() {
        guard hasMore, loadTask == nil else { return }
        if archives.isEmpty { contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading() }
        loadTask = Task { [weak self, fetch, collection, nextPage] in
            guard !Task.isCancelled else { return }
            // Defer footer changes until after willDisplay has returned.
            if nextPage > 1 { self?.showFooter() }
            do {
                let result = try await fetch(collection, nextPage)
                guard let self, !Task.isCancelled else { return }
                append(result.items, total: result.total)
            } catch {
                guard let self, !Task.isCancelled else { return }
                tableView.tableFooterView = nil
                loadTask = nil
                if archives.isEmpty { showFailure(error) }
                PlayerLog.log("[UserSpaceCollections] load failed: \(error)")
            }
        }
    }

    private func showFooter() {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 44)
        spinner.startAnimating()
        tableView.tableFooterView = spinner
    }

    private func showFailure(_ error: Error) {
        var failure = UIContentUnavailableConfiguration.empty()
        failure.text = String(localized: "Failed to Load")
        failure.secondaryText = error.localizedDescription
        failure.image = UIImage(systemName: "exclamationmark.triangle")
        failure.button = .filled()
        failure.button.title = String(localized: "Retry")
        failure.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.loadNextPage() }
        contentUnavailableConfiguration = failure
    }

    private func append(_ items: [UserSpaceCollectionArchive], total: Int) {
        tableView.tableFooterView = nil
        let previousCount = archives.count
        FeedCollectionPolicy.appendDeduplicated(to: &archives, incoming: items, id: \.aid)
        nextPage += 1
        hasMore = !items.isEmpty && archives.count < total
        loadTask = nil
        if archives.isEmpty {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.text = String(localized: "No Videos")
            empty.image = UIImage(systemName: "film.stack")
            contentUnavailableConfiguration = empty
        } else if previousCount == 0 {
            contentUnavailableConfiguration = nil
            let play = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.playAll()
            })
            play.accessibilityLabel = String(localized: "Play All")
            navigationItem.rightBarButtonItem = play
            tableView.reloadData()
        } else if archives.count > previousCount {
            let paths = (previousCount..<archives.count).map { IndexPath(row: $0, section: 0) }
            tableView.insertRows(at: paths, with: .none)
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard archives.indices.contains(indexPath.row),
              let target = archives[indexPath.row].target(ownerName: ownerName) else { return }
        openVideo(target)
    }

    private func playAll() {
        guard let first = archives.first?.target(ownerName: ownerName) else { return }
        if let queue = collection.playbackQueue(archives: archives, ownerName: ownerName) {
            PlayerViewModel.shared.setPlaybackQueue(queue)
        }
        openVideo(first)
    }
}

extension UserSpaceCollectionArchive {
    func target(ownerName: String) -> VideoRouteTarget? {
        VideoRouteTarget.make(bvid: bvid, aid: aid, title: title, coverURL: pic ?? "",
                              ownerName: ownerName, durationSeconds: duration ?? 0)
    }
}

extension UserSpaceCollection {
    func playbackQueue(archives: [UserSpaceCollectionArchive], ownerName: String) -> PlaybackQueueContext? {
        let items = archives.compactMap { item -> PlaybackQueueItem? in
            guard let target = item.target(ownerName: ownerName) else { return nil }
            return PlaybackQueueItem(
                id: "collection:\(id):\(item.aid)", aid: item.aid, cid: 0, bvid: item.bvid ?? "",
                title: item.title, artist: ownerName, coverURL: item.pic, duration: TimeInterval(item.duration ?? 0),
                source: .ugc, originRoute: .videoDetail(target), originScreenRoute: .video(target.videoID)
            )
        }
        guard items.count > 1 else { return nil }
        return PlaybackQueueContext(
            kind: kind == .season ? .ugcSeason(seasonId: collectionId) : .playlist(name: name),
            items: items, currentIndex: 0, queueTitle: name
        )
    }
}
