import UIKit

@MainActor
final class VideoDetailPartsPageController: UIViewController, UISearchResultsUpdating {
    typealias State = VideoDetailPartsPageState

    private let episodes = VideoEpisodeCollectionViewController()
    private let sections = PillBarView<Int>()
    private let empty = UIContentUnavailableView(configuration: UIContentUnavailableConfiguration.search())
    private let search = UISearchController(searchResultsController: nil)
    private let toggle = UIBarButtonItem()
    private lazy var sectionHeight = sections.heightAnchor.constraint(equalToConstant: 0)
    private var state: State?
    private var onMode: ((VideoEpisodeDrawerDisplayMode) -> Void)?
    private var onFinish: ((State.Selection?) -> Void)?
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        definesPresentationContext = true
        navigationItem.largeTitleDisplayMode = .never
        toggle.accessibilityIdentifier = "video.episodes.displayMode"
        toggle.target = self
        toggle.action = #selector(toggleMode)
        navigationItem.rightBarButtonItem = toggle
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.finish(nil)
        })
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Search episodes")
        navigationItem.preferredSearchBarPlacement = .stacked
        navigationItem.hidesSearchBarWhenScrolling = true

        empty.isUserInteractionEnabled = false
        empty.isHidden = true
        addChild(episodes)
        let content: [UIView] = [sections, episodes.view, empty]
        let safe = view.safeAreaLayoutGuide
        for child in content {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            ])
        }
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            sections.topAnchor.constraint(equalTo: safe.topAnchor), sectionHeight,
            episodes.view.topAnchor.constraint(equalTo: sections.bottomAnchor),
            episodes.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            empty.topAnchor.constraint(equalTo: episodes.view.topAnchor),
            empty.bottomAnchor.constraint(equalTo: episodes.view.bottomAnchor),
        ])
        episodes.didMove(toParent: self)
        setContentScrollView(episodes.contentScrollView(for: .top), for: .top)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self,
                                 UITraitUserInterfaceStyle.self]) { (page: VideoDetailPartsPageController, _) in
            page.render()
        }
        render()
    }

    func update(source: State.Source, mode: VideoEpisodeDrawerDisplayMode,
                onMode: @escaping (VideoEpisodeDrawerDisplayMode) -> Void,
                onFinish: @escaping (State.Selection?) -> Void) {
        guard !finished else { return }
        self.onMode = onMode
        self.onFinish = onFinish
        state = State(source: source, mode: mode, previous: state)
        if isViewLoaded { render() }
    }

    @objc func toggleMode() {
        guard !finished, let next = state?.mode.next else { return }
        state?.mode = next
        render()
        onMode?(next)
    }

    func selectSection(_ id: Int) {
        guard !finished, state?.sectionID != id else { return }
        state?.selectSection(id)
        render()
    }

    func updateSearchResults(for searchController: UISearchController) {
        guard !finished, searchController === search, state?.canSearch == true,
              search.searchBar.searchTextField.markedTextRange == nil else { return }
        let query = search.searchBar.text ?? ""
        guard query != state?.query else { return }
        state?.search(query)
        renderList()
    }

    private func render() {
        guard !finished, let state, isViewLoaded else { return }
        title = state.title
        toggle.image = UIImage(systemName: state.mode.toggleIconName)
        toggle.accessibilityLabel = state.mode == .list ? String(localized: "Grid View") : String(localized: "List View")
        if state.canSearch {
            if search.searchBar.text != state.query, search.searchBar.searchTextField.markedTextRange == nil {
                search.searchBar.text = state.query
            }
            search.searchResultsUpdater = self
            if navigationItem.searchController !== search { navigationItem.searchController = search }
        } else if navigationItem.searchController != nil {
            search.searchResultsUpdater = nil
            search.isActive = false
            search.searchBar.text = ""
            navigationItem.searchController = nil
        }

        let showSections = state.sections.count > 1
        sections.isHidden = !showSections
        if showSections {
            sections.configure(entries: state.sections.map {
                .init(id: $0.id, title: $0.title.isEmpty ? String(localized: "Episodes") : $0.title)
            }, selection: state.sectionID, style: .filterChip, horizontalInset: AppSpacing.l, verticalInset: 6) { [weak self] id in
                self?.selectSection(id)
            }
        }
        sectionHeight.constant = showSections ? sections.intrinsicBarHeight(for: .filterChip, verticalInset: 6) : 0
        renderList()
    }

    private func renderList() {
        guard let state else { return }
        let snapshot = state.snapshot(regular: traitCollection.horizontalSizeClass == .regular)
        empty.isHidden = !snapshot.rows.isEmpty
        if snapshot.rows.isEmpty {
            var searchState = UIContentUnavailableConfigurationState(traitCollection: traitCollection)
            searchState.searchText = state.query
            empty.configuration = UIContentUnavailableConfiguration.search().updated(for: searchState)
        }
        // The child is pinned to the keyboard guide and receives the sheet's natural safe area.
        episodes.update(items: snapshot.rows.map(\.item), displayMode: state.mode, gridColumnCount: snapshot.columns,
                        scrollToActiveID: snapshot.activeID, scrollContextKey: snapshot.contextKey,
                        desiredBottomSafeAreaInset: 0) { [weak self] index in
            guard snapshot.rows.indices.contains(index) else { return }
            self?.finish(snapshot.rows[index].selection)
        }
    }

    private func finish(_ selection: State.Selection?) {
        guard !finished else { return }
        finished = true
        let callback = onFinish
        tearDown()
        callback?(selection)
    }

    func tearDown() {
        finished = true
        onMode = nil
        onFinish = nil
        search.searchResultsUpdater = nil
        if search.isActive { search.isActive = false }
    }
}
