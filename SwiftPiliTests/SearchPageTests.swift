import SwiftData
import Testing
import UIKit
@testable import SwiftPili

@MainActor
@Suite("Native search page")
struct SearchPageTests {
    @Test func inlineSearchAndSuggestionsStayOnTheSameSide() {
        let safe = CGRect(x: 14, y: 42, width: 892, height: 570)
        let fold = CGRect(x: 460, y: 0, width: 28, height: 669)
        let flat = SearchPageController.searchColumn(in: safe, division: nil, rtl: false)
        #expect(flat.width == ReadableWidth.feed && flat.midX == safe.midX)
        let left = SearchPageController.searchColumn(in: safe, division: fold, rtl: false)
        let right = SearchPageController.searchColumn(in: safe, division: fold, rtl: true)
        #expect(left.minX == safe.minX && left.maxX == fold.minX)
        #expect(right.minX == fold.maxX && right.maxX == safe.maxX)
    }

    @Test func dividedSearchUsesBothPanesWithoutMirroredMargins() {
        let width: CGFloat = 951 - 84 - 32
        let fold = CGRect(x: 455.5 - 16, y: 0, width: 40, height: 700)
        let margins = HomeFeedMargins(width: width, division: fold)
        for rtl in [false, true] {
            for count in [2, 4] {
                let group = margins.searchGroup(width: width, count: count, height: 44, rtl: rtl)
                let widths = group.subitems.map { $0.layoutSize.widthDimension.dimension }
                #expect(widths.count == count)
                let left = (rtl ? Array(widths.reversed()) : widths).prefix(count / 2).reduce(0, +)
                let gap = count == 4 ? AppSpacing.column : 0
                #expect(left + gap == fold.minX - (margins.spacing - fold.width) / 2)
                #expect(widths.reduce(0, +) + 2 * gap + margins.spacing == width)
            }
        }
    }

    @Test(arguments: [288, 358, 434, 708])
    func historyTargetsFitAndWrap(width: Int) throws {
        let words = ["A", "猫", "一段足够长的搜索词用来检查窄屏自动换行和边距", "Swift", "视频", "B"]
        for size in [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge] {
            let traits = UITraitCollection(preferredContentSizeCategory: size)
            let layout = SearchKeywordFlowView.measureLayout(keywords: words, maxWidth: CGFloat(width), traitCollection: traits)
            #expect(layout.frames.count == words.count)
            for frame in layout.frames {
                #expect(frame.width >= 44 && frame.height >= 44)
                #expect(frame.minX >= 0 && frame.maxX <= CGFloat(width))
            }
            for (a, b) in zip(layout.frames, layout.frames.dropFirst()) {
                #expect(b.minX - a.maxX >= 12 || b.minY - a.maxY >= 12)
            }
            let last = try #require(layout.frames.last)
            #expect(last.maxY == layout.totalHeight)
        }
    }

    @Test func trendingLayoutRespectsDivisionAndLargeText() {
        typealias Idle = SearchIdleCollectionViewController
        #expect(Idle.trendingColumns(width: 740, divided: false, accessibility: false) == 2)
        #expect(Idle.trendingColumns(width: 740, divided: true, accessibility: false) == 2)
        #expect(Idle.trendingColumns(width: 390, divided: false, accessibility: true) == 1)
        #expect(Idle.trendingColumns(width: 300, divided: false, accessibility: false) == 1)
    }

    @Test func changingNavigationPlacementKeepsOneFieldAndDraft() throws {
        let page = SearchPageController(model: SearchViewModel(), coordinator: AppCoordinator())
        defer { page.tearDown() }
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 760)
        page.additionalSafeAreaInsets = .init(top: 50, left: 12, bottom: 0, right: 34)
        let field = try #require(page.view.subviews.compactMap { $0 as? UISearchBar }.first)
        field.text = "draft"
        let idle = try #require(page.children.compactMap { $0 as? SearchIdleCollectionViewController }.first)
        for inBar in [true, true, false] {
            page.placeSearchInNavigationBar(inBar)
            page.view.layoutIfNeeded()
            #expect((page.navigationItem.titleView === field) == inBar)
            #expect(field.text == "draft")
            let frame = idle.view.convert(idle.view.bounds, to: page.view)
            let safe = page.view.safeAreaLayoutGuide.layoutFrame
            // Coordinate conversion at 3x can differ by a few floating point ULPs.
            let expectedTop = inBar ? safe.minY : field.frame.maxY
            #expect(abs(frame.minY - expectedTop) < 0.001)
            #expect(frame.minX == safe.minX && frame.maxX == safe.maxX)
        }
    }

    @Test("Repeated host updates preserve pending search input")
    func repeatedHostUpdatesPreserveInput() throws {
        let model = SearchViewModel(initialType: .article)
        let page = SearchPageController(model: model, coordinator: AppCoordinator())
        defer { page.tearDown() }
        page.applyHostEnvironment(.init())
        let bar = try #require(page.view.subviews.compactMap { $0 as? UISearchBar }.first)
        bar.text = "pending"
        page.applyHostEnvironment(.init())
        #expect(bar.text == "pending")
        page.applyHostEnvironment(.init(scrollToTopTick: 1))
        #expect(bar.text == "pending")
    }

    @Test("History updates keep the search field and controllers mounted; teardown detaches the delegate")
    func historyAndInput() throws {
        let model = SearchViewModel(initialType: .article)
        let store = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = store.mainContext
        let page = SearchPageController(model: model, coordinator: AppCoordinator(), initialKeyword: "initial",
                                        modelContext: context)
        page.applyHostEnvironment(.init(bottomSafeAreaInset: 20))
        let bar = try #require(page.view.subviews.compactMap { $0 as? UISearchBar }.first)
        let idle = try #require(page.children.compactMap { $0 as? SearchIdleCollectionViewController }.first)
        let list = try #require(idle.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(bar.text == "initial")
        #expect(model.selectedType == .article)
        context.insert(SearchHistoryItem(keyword: "first"))
        try context.save()
        #expect(page.history == ["first"])
        #expect(list.numberOfItems(inSection: 0) == 1)
        page.searchBar(bar, textDidChange: "draft")
        page.clearHistory()
        #expect(list.numberOfItems(inSection: 0) == 0)
        #expect(model.keyword == "draft")
        #expect(page.children.count == 2)
        #expect(bar.delegate === page)
        page.tearDown()
        #expect(bar.delegate == nil)
        #expect(page.children.isEmpty)
        context.insert(SearchHistoryItem(keyword: "later"))
        try context.save()
        #expect(page.history.isEmpty)
        page.searchBar(bar, textDidChange: "ignored")
        #expect(model.keyword == "draft")
    }

    @Test("Pages load newest twenty and share a clear that also removes hidden and pending rows")
    func historyInitialLoadAndClearAll() throws {
        let store = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = store.mainContext
        for index in 0..<25 {
            context.insert(SearchHistoryItem(keyword: String(index), searchedAt: Date(timeIntervalSince1970: Double(index))))
        }
        try context.save()
        let coordinator = AppCoordinator()
        let root = SearchPageController(model: SearchViewModel(), coordinator: coordinator, modelContext: context)
        let pushed = SearchPageController(model: SearchViewModel(), coordinator: coordinator, modelContext: context)
        root.loadViewIfNeeded()
        pushed.loadViewIfNeeded()
        defer {
            root.tearDown()
            pushed.tearDown()
        }
        #expect(root.history == (5...24).reversed().map { String($0) })
        context.insert(SearchHistoryItem(keyword: "pending"))
        pushed.clearHistory()
        #expect(root.history.isEmpty)
        #expect(pushed.history.isEmpty)
        try context.save()
        let remaining = try context.fetchCount(FetchDescriptor<SearchHistoryItem>())
        #expect(remaining == 0)
    }

    @Test("Cancel restores the submitted query; clear invalidates its generation and resets filters")
    func cancelAndClear() throws {
        let model = SearchViewModel(initialType: .user)
        model.keyword = "submitted"
        _ = model.prepareSearch(modelContext: nil)
        _ = model.prepareTypeChange(to: .video)
        _ = model.prepareFilterChange(duration: .under10)
        let generation = model.resultGeneration
        let page = SearchPageController(model: model, coordinator: AppCoordinator())
        page.loadViewIfNeeded()
        let bar = try #require(page.view.subviews.compactMap { $0 as? UISearchBar }.first)
        page.searchBar(bar, textDidChange: "new draft")
        page.searchBarCancelButtonClicked(bar)
        #expect(model.keyword == "submitted")
        #expect(model.isCurrentResult(generation: generation))
        #expect(model.duration == .under10)
        let clear = try #require(bar.searchTextField.rightView as? UIButton)
        clear.sendActions(for: .touchUpInside)
        #expect(!model.isCurrentResult(generation: generation))
        #expect(model.prepareLoadMore(generation: generation) == nil)
        #expect(model.keyword.isEmpty && !model.hasSearched && !model.hasActiveVideoFilters)
        #expect(model.selectedType == .user)
        page.tearDown()
    }

    @Test(arguments: [288, 390])
    func filterOptionsReflowWithTextSize(width: Int) throws {
        let page = SearchVideoFilterController(draft: .init()) { _ in }
        page.view.frame = CGRect(x: 0, y: 0, width: width, height: 640)
        let scroll = try #require(page.view.subviews.compactMap { $0 as? UIScrollView }.first)
        let stack = try #require(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraLarge] {
            page.traitOverrides.preferredContentSizeCategory = category
            page.view.updateTraitsIfNeeded()
            page.view.layoutIfNeeded()
            for group in stack.arrangedSubviews where !(group is UILabel) {
                let frames = group.subviews.compactMap { ($0 as? UIButton)?.frame }
                #expect(!frames.isEmpty)
                for frame in frames {
                    #expect(frame.width >= 44 && frame.height >= 44)
                    #expect(frame.minX >= 0 && frame.maxX <= group.bounds.width)
                }
                for (a, b) in zip(frames, frames.dropFirst()) {
                    #expect(b.minY - a.maxY >= 8 || b.minX - a.maxX >= 8 || a.minX - b.maxX >= 8)
                }
            }
        }
    }

    @Test("Filter edits remain local until Done, and Reset preserves the video order")
    func filterSheet() throws {
        let model = SearchViewModel()
        model.keyword = "test"
        _ = model.prepareSearch(modelContext: nil)
        _ = model.prepareFilterChange(videoOrder: .pubdate)
        let initialGeneration = model.resultGeneration
        var submissions = 0
        let page = SearchVideoFilterController(draft: .init(model)) { draft in
            submissions += 1
            _ = draft.apply(to: model)
        }
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        page.view.layoutIfNeeded()
        let scroll = try #require(page.view.subviews.compactMap { $0 as? UIScrollView }.first)
        let stack = try #require(scroll.subviews.compactMap { $0 as? UIStackView }.first)
        let groups = stack.arrangedSubviews.filter { !($0 is UILabel) }
        #expect(groups.count == 3)
        for group in groups {
            let buttons = group.subviews.compactMap { $0 as? UIButton }
            let button = try #require(buttons.dropFirst().first)
            button.sendActions(for: .touchUpInside)
        }
        #expect(page.draft.count == 3)
        #expect(submissions == 0 && !model.hasActiveVideoFilters)
        #expect(model.resultGeneration == initialGeneration)
        let done = try #require(page.navigationItem.rightBarButtonItem?.primaryAction)
        UIButton().sendAction(done)
        #expect(submissions == 1 && model.hasActiveVideoFilters)
        #expect(!model.isCurrentResult(generation: initialGeneration))
        let reset = try #require(page.navigationItem.leftBarButtonItem?.primaryAction)
        UIButton().sendAction(reset)
        #expect(submissions == 2 && !model.hasActiveVideoFilters)
        #expect(model.videoOrder == .pubdate)
    }

    @Test("Every tab exposes only its own sort options and video filters")
    func tabFilters() throws {
        let model = SearchViewModel()
        let bar = SearchFilterBar()
        let buttons = bar.arrangedSubviews.compactMap { $0 as? UIButton }
        let order = try #require(buttons.first)
        let filter = try #require(buttons.last)
        for type in SearchType.allCases {
            _ = model.prepareTypeChange(to: type)
            bar.configure(model)
            let count: Int = switch type {
            case .all, .video: SearchVideoOrder.allCases.count
            case .article: SearchArticleOrder.allCases.count
            case .user: SearchUserOrder.allCases.count
            default: 0
            }
            #expect(bar.isHidden == (count == 0))
            #expect((order.menu?.children.count ?? 0) == count)
            #expect(filter.isHidden == (type != .video && type != .all))
        }
    }

    @Test("An off-window page follows sibling saves and clears until teardown")
    func historyAcrossContexts() throws {
        let store = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let page = SearchPageController(model: SearchViewModel(), coordinator: AppCoordinator(), modelContext: store.mainContext)
        page.loadViewIfNeeded()
        let writer = ModelContext(store)
        let model = SearchViewModel()
        model.keyword = " swift "
        _ = model.prepareSearch(modelContext: writer)
        try writer.save()
        #expect(page.history == ["swift"])

        for item in try writer.fetch(FetchDescriptor<SearchHistoryItem>()) {
            writer.delete(item)
        }
        try writer.save()
        #expect(page.history.isEmpty)
        page.tearDown()
        writer.insert(SearchHistoryItem(keyword: "later"))
        try writer.save()
        #expect(page.history.isEmpty)
    }

    @Test("A different container's save does not refetch pending history")
    func historyIgnoresOtherContainers() throws {
        let store = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let other = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let page = SearchPageController(model: SearchViewModel(), coordinator: AppCoordinator(), modelContext: store.mainContext)
        page.loadViewIfNeeded()
        defer { page.tearDown() }
        store.mainContext.insert(SearchHistoryItem(keyword: "pending"))
        other.mainContext.insert(SearchHistoryItem(keyword: "unrelated"))
        try other.mainContext.save()
        #expect(page.history.isEmpty)
        try store.mainContext.save()
        #expect(page.history == ["pending"])
    }

    @Test("SwiftData search history keeps one entry per normalized term")
    func historyStorage() throws {
        let store = try ModelContainer(for: SearchHistoryItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = SearchViewModel()
        for text in [" swift  ", "video", "swift"] {
            model.keyword = text
            _ = model.prepareSearch(modelContext: store.mainContext)
        }
        let query = FetchDescriptor<SearchHistoryItem>(sortBy: [SortDescriptor(\.searchedAt, order: .reverse)])
        let keywords = try store.mainContext.fetch(query).map(\.keyword)
        #expect(keywords == ["swift", "video"])
    }
}
