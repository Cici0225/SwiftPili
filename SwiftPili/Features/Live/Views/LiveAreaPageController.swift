import UIKit

@MainActor
final class LiveAreaPageController: UIViewController, UISearchResultsUpdating {
    private let search = UISearchController(searchResultsController: nil)
    private let browser = UIStackView()
    private let pills = PillBarView<Int>()
    private let sidebar = LiveAreaSidebarViewController()
    private let divider = UIView()
    private let grid = LiveAreaGridViewController()
    private let results = LiveAreaSearchTableViewController()
    private lazy var pillHeight = pills.heightAnchor.constraint(equalToConstant: 0)
    private lazy var sidebarWidth = sidebar.view.widthAnchor.constraint(equalToConstant: 212)
    private lazy var dividerHeight = divider.heightAnchor.constraint(equalToConstant: 0.5)
    private lazy var dividerWidth = divider.widthAnchor.constraint(equalToConstant: 0.5)

    private var areas: [LiveParentArea] = []
    private var focusedParentID: Int?
    private var selectedSection: LiveSection = .recommended
    private var query = ""
    private var onSelect: ((LiveSection) -> Void)?
    private var onDone: (() -> Void)?

    init(initialParentID: Int? = nil) {
        focusedParentID = initialParentID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(
        areas: [LiveParentArea], selectedSection: LiveSection,
        onSelect: @escaping (LiveSection) -> Void, onDone: @escaping () -> Void
    ) {
        self.areas = areas
        self.selectedSection = selectedSection
        self.onSelect = onSelect
        self.onDone = onDone
        if focusedParentID == nil { focusedParentID = areas.first?.id }
        if isViewLoaded { render() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = String(localized: "All Tags")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.search.isActive = false
            self?.onDone?()
        })
        definesPresentationContext = true
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Search categories")
        search.searchResultsUpdater = self
        navigationItem.searchController = search
        navigationItem.preferredSearchBarPlacement = .stacked
        navigationItem.hidesSearchBarWhenScrolling = false

        view.addSubview(browser)
        browser.addArrangedSubview(pills)
        addChild(sidebar)
        browser.addArrangedSubview(sidebar.view)
        sidebar.didMove(toParent: self)
        divider.backgroundColor = UIColor.separator.withAlphaComponent(0.4)
        browser.addArrangedSubview(divider)
        addChild(grid)
        browser.addArrangedSubview(grid.view)
        grid.didMove(toParent: self)
        addChild(results)
        view.addSubview(results.view)
        results.didMove(toParent: self)

        let safe = view.safeAreaLayoutGuide
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let contentViews: [UIView] = [browser, results.view]
        for content in contentViews {
            content.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: safe.topAnchor),
                content.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: content === browser ? view.bottomAnchor : view.keyboardLayoutGuide.topAnchor),
            ])
        }
        // The keyboard guide can be unpositioned until the sheet joins a window.
        let fallback = results.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        fallback.priority = .defaultHigh
        fallback.isActive = true
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _) in self.render()
        }
        render()
    }

    func updateSearchResults(for searchController: UISearchController) {
        let field = searchController.searchBar.searchTextField
        guard field.markedTextRange == nil else { return }
        let text = (field.text ?? "").trimmingCharacters(in: .whitespaces)
        guard text != query else { return }
        if text.isEmpty != query.isEmpty, !UIAccessibility.isReduceMotionEnabled {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.16
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.layer.add(transition, forKey: "searchTransition")
        }
        query = text
        render()
    }

    private func render() {
        browser.isHidden = areas.isEmpty || !query.isEmpty
        guard let parent = areas.first(where: { $0.id == focusedParentID }) ?? areas.first else {
            results.view.isHidden = true
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "tag")
            empty.text = String(localized: "No Categories")
            empty.secondaryText = String(localized: "Could not load the live category list.")
            contentUnavailableConfiguration = empty
            return
        }

        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if !query.isEmpty {
            renderSearch(isAccessibilitySize: accessible)
            return
        }

        results.view.isHidden = true
        contentUnavailableConfiguration = nil
        let regular = traitCollection.horizontalSizeClass == .regular
        configureParents(activeID: parent.id, split: regular && !accessible)
        grid.update(
            parentID: parent.id, parentName: parent.name,
            isAllSelected: isSelected(parentID: parent.id, areaID: 0),
            items: parent.list.map { area in
                UIKitLiveAreaGridItem(
                    parentID: parent.id, areaID: area.id, name: area.name, pic: area.pic,
                    isSelected: isSelected(parentID: parent.id, areaID: area.id)
                )
            },
            isRegularWidth: regular, isAccessibilitySize: accessible,
            onSelectAll: { [weak self] in
                self?.select(parentID: parent.id, areaID: 0, name: parent.name)
            },
            onSelectArea: { [weak self] item in
                self?.select(parentID: item.parentID, areaID: item.areaID, name: item.name)
            }
        )
    }

    private func configureParents(activeID: Int, split: Bool) {
        let selectorSize = split ? sidebarWidth : pillHeight
        if !selectorSize.isActive {
            let compact = [pillHeight, dividerHeight]
            let wide = [sidebarWidth, dividerWidth]
            NSLayoutConstraint.deactivate(split ? compact : wide)
            browser.axis = split ? .horizontal : .vertical
            pills.isHidden = split
            sidebar.view.isHidden = !split
            NSLayoutConstraint.activate(split ? wide : compact)
        }

        let focus: (Int) -> Void = { [weak self] id in
            guard let self, id != activeID else { return }
            focusedParentID = id
            render()
        }
        if split {
            sidebar.update(
                parents: areas.map { .init(id: $0.id, name: $0.name) },
                activeParentID: activeID, onSelectParent: focus
            )
        } else {
            pills.configure(
                entries: areas.map { .init(id: $0.id, title: $0.name) },
                selection: activeID, style: .filterChip, horizontalInset: AppSpacing.l,
                verticalInset: 6, onSelect: focus
            )
            pillHeight.constant = pills.intrinsicBarHeight(for: .filterChip, verticalInset: 6)
        }
    }

    private func renderSearch(isAccessibilitySize: Bool) {
        let matches = areas.flatMap { parent in
            parent.list.compactMap { area -> UIKitLiveAreaSearchMatch? in
                guard area.name.localizedStandardContains(query) else { return nil }
                return UIKitLiveAreaSearchMatch(
                    parentID: parent.id, parentName: parent.name, areaID: area.id, areaName: area.name,
                    pic: area.pic, isSelected: isSelected(parentID: parent.id, areaID: area.id)
                )
            }
        }
        results.update(matches: matches, isAccessibilitySize: isAccessibilitySize) { [weak self] match in
            self?.select(parentID: match.parentID, areaID: match.areaID, name: match.areaName)
        }
        results.view.isHidden = matches.isEmpty
        if matches.isEmpty {
            var state = UIContentUnavailableConfigurationState(traitCollection: traitCollection)
            state.searchText = query
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.search().updated(for: state)
        } else {
            contentUnavailableConfiguration = nil
        }
    }

    private func isSelected(parentID: Int, areaID: Int) -> Bool {
        guard case let .area(parent, area, _) = selectedSection else { return false }
        return parent == parentID && area == areaID
    }

    private func select(parentID: Int, areaID: Int, name: String) {
        search.isActive = false
        onSelect?(.area(parentID: parentID, areaID: areaID, name: name))
    }
}
