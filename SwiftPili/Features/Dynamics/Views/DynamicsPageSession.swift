import Observation
import UIKit

@MainActor
private final class DynamicsTabCache {
    private var lastSourceRevision: UInt64?
    private var fingerprints: [DynamicsItemFingerprint] = []

    func sync(
        primaryTab: DynamicsPrimaryTab,
        tabSelection: DynamicFeedSelection,
        viewModel: DynamicsViewModel,
        peopleCatalog: DynamicsFollowingPeopleCatalog,
        isAccessibilitySize: Bool
    ) -> DynamicsFeedSnapshot {
        let tabItems = viewModel.displayedItems(for: tabSelection)
        let sourceRevision = viewModel.itemsRevision
        let isLoggedIn = AuthManager.shared.isLoggedIn
        let showsPeopleRail = isLoggedIn && primaryTab == .all
        let feedbackState: DynamicsEmptyFeedbackState = if !isLoggedIn {
            .signIn
        } else if tabItems.isEmpty, let tabError = viewModel.displayedError(for: tabSelection) {
            .error(tabSelection == .category(.bangumi)
                ? tabError + "\n" + String(localized: "This usually means the account isn't following any anime yet.")
                : tabError)
        } else if tabItems.isEmpty, viewModel.displayedHasLoaded(for: tabSelection) {
            .empty(tabSelection)
        } else {
            .none
        }
        let peopleHeader: DynamicsPeopleHeaderState?
        if showsPeopleRail {
            let activeMID = tabSelection.authorMID
            let selectedPerson = peopleCatalog.person(for: activeMID)
            peopleHeader = DynamicsPeopleHeaderState(
                people: peopleCatalog.recentPeople,
                selectedMID: activeMID,
                selectedPerson: selectedPerson,
                viewingPersonName: nil,
                isLoading: peopleCatalog.isLoadingRecent,
                hasLoaded: peopleCatalog.recentHasLoaded,
                hasMore: peopleCatalog.recentHasMore,
                failure: peopleCatalog.recentFailure,
                usesAccessibilityLayout: isAccessibilitySize
            )
        } else {
            peopleHeader = nil
        }

        if lastSourceRevision != sourceRevision {
            lastSourceRevision = sourceRevision
            fingerprints = tabItems.map(DynamicsItemFingerprint.init)
        }

        return DynamicsFeedSnapshot(
            items: tabItems,
            fingerprints: fingerprints,
            itemsRevision: sourceRevision,
            peopleHeader: peopleHeader,
            feedback: feedbackState,
            showsPaginationSpinner: viewModel.displayedIsLoading(for: tabSelection) && !tabItems.isEmpty,
            placeholderCount: (isLoggedIn && tabItems.isEmpty && feedbackState == .none) ? 6 : 0
        )
    }
}

struct DynamicsAuthorSelection {
    private(set) var mid: Int?

    @MainActor mutating func selectAuthor(_ next: Int?) -> DynamicFeedSelection {
        mid = mid == next ? nil : next
        return allSelection
    }

    @MainActor mutating func selectTab(_ tab: DynamicsPrimaryTab, from current: DynamicsPrimaryTab) -> DynamicFeedSelection {
        if tab == .article { return .category(.article) }
        if current == .all { mid = nil }
        return allSelection
    }

    @MainActor private var allSelection: DynamicFeedSelection {
        if let mid { return .people(authorMID: mid) }
        return .category(.all)
    }
}

@MainActor
final class DynamicsPageSession {
    let account: DynamicsPageAccount
    let coordinator: AppCoordinator
    let model = DynamicsViewModel()
    private weak var page: DynamicsPageController?
    private let people = DynamicsFollowingPeopleCatalog()
    private let groups = DynamicsFollowGroupStore()
    private let cache = DynamicsTabCache()
    private var author = DynamicsAuthorSelection()
    private let preview = DynamicsPreview()
    private var comments: DynamicsCommentPresentation?
    private let links = ContentLinkLifetime()
    private var environment = CommentFeedEnvironment()
    private var parentLink: ContentLinkContext?
    private var defersLinks = false
    private var reducesMotion = false
    private var initialTask: Task<Void, Never>?
    private var groupTask: Task<Void, Never>?
    private var revision = 0

    init(page: DynamicsPageController, account: DynamicsPageAccount, coordinator: AppCoordinator) {
        self.page = page
        self.account = account
        self.coordinator = coordinator
    }

    func start() {
        guard page != nil, initialTask == nil else { return }
        FeedPerformanceSignposts.screenAdmission(.dynamics)
        initialTask = Task { [account, model, people, groups] in
            guard !Task.isCancelled, account.isCurrent else { return }
            async let recent: Void = people.loadRecentPeopleIfNeeded()
            async let tags: Void = groups.loadTagsIfNeeded()
            if model.items.isEmpty { await model.load() }
            _ = await (recent, tags)
        }
    }

    func stop() {
        page = nil
        initialTask?.cancel()
        groupTask?.cancel()
        preview.dismiss()
        comments?.close(animated: false)
        links.deactivate()
        coordinator.contentLinks.cancel(lifetimeID: links.id)
    }

    func update(_ environment: CommentFeedEnvironment, parentLink: ContentLinkContext?, defersLinks: Bool,
                reducesMotion: Bool) {
        self.environment = environment
        self.parentLink = parentLink
        self.defersLinks = defersLinks
        self.reducesMotion = reducesMotion
        comments?.update(environment, parentLink: parentLink, reducesMotion: reducesMotion, defersLinks: defersLinks)
        render()
    }

    private func render() {
        guard let page, account == .capture() else { return }
        revision += 1
        let current = revision
        let traits = environment.snapshot
        let (header, picker, snapshot, accent) = withObservationTracking {
            let selection = model.selection
            let tab = DynamicsPrimaryTab(selection: selection)
            let header = DynamicsPageHeader(
                activeTab: tab, showsCompose: account.loggedIn && DynamicsPageHeader.inlineCompose(
                    idiom: page.traitCollection.userInterfaceIdiom, regular: traits.horizontalSizeClass == .regular
                ),
                tags: account.loggedIn && tab == .all && author.mid == nil ? groups.tags : [],
                selectedTag: groups.selectedTag, loading: groups.isLoadingMembers,
                onSelectTab: { [weak self] in self?.selectTab($0) },
                onSelectGroup: { [weak self] in self?.selectGroup($0) },
                onCompose: { [weak page] in page?.compose() }
            )
            let picker = DynamicsFollowingPickerState(catalog: people, selectedMID: selection.authorMID)
            let snapshot = cache.sync(primaryTab: tab, tabSelection: selection, viewModel: model, peopleCatalog: people,
                                      isAccessibilitySize: traits.dynamicTypeSize.isAccessibilityCategory)
            return (header, picker, snapshot, UIColor.biliAccent)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.revision == current else { return }
                self.render()
            }
        }
        let selection = model.selection
        let actions = actions(for: selection)
        page.setRefresh(actions.onRefresh)
        page.updateAccount(account, model: model, picker: picker)
        page.render(header, accent: accent, reduceTransparency: traits.accessibilityReduceTransparency)
        page.activeFeed?.update(snapshot: snapshot, interactionStore: model.interactions, actions: actions,
                                onOpenURL: { [weak self] in self?.openURL($0, selection: selection) })
        page.didFinishHostUpdate()
    }

    private func selectGroup(_ tag: RelationTag?) {
        groupTask?.cancel()
        groupTask = Task { [groups, model, account] in
            guard !Task.isCancelled, account.isCurrent else { return }
            await groups.selectTag(tag) { if account.isCurrent { model.activeFollowGroupMIDs = $0 } }
        }
    }

    private func selectTab(_ tab: DynamicsPrimaryTab) {
        let target = author.selectTab(tab, from: DynamicsPrimaryTab(selection: model.selection))
        select(target)
    }

    private func selectAuthor(_ mid: Int?) {
        let target = author.selectAuthor(mid)
        select(target)
    }

    private func select(_ target: DynamicFeedSelection) {
        guard account == .capture(), model.selection != target else { return }
        links.invalidate()
        coordinator.contentLinks.cancel(lifetimeID: links.id)
        model.select(target)
    }

    func openURL(_ url: URL, selection: DynamicFeedSelection) {
        guard page != nil, account == .capture(), selection == model.selection else { return }
        let scope = links.capture().guarded { [weak model, account] in
            account == .capture() && model?.selection == selection
        }
        let origin = parentLink?.joining(scope, presentsFeedback: false) ?? scope
        guard origin.isCurrent() else { return }
        if !defersLinks && BiliURLParser.handlesContent(url) {
            coordinator.openContentURL(url, context: origin)
        } else {
            coordinator.contentLinks.cancel()
            environment.openURL?(url)
        }
    }

    private func showComments(_ item: DynamicFeedResult.DynamicItem) {
        guard let page, account == .capture(), comments == nil else { return }
        let sheet = DynamicsCommentPresentation(item)
        guard sheet.present(from: page, environment: environment, parentLink: parentLink,
                            reducesMotion: reducesMotion, defersLinks: defersLinks,
                            onClose: { [weak self] in self?.comments = nil }) else { return }
        comments = sheet
    }

    private func actions(for selection: DynamicFeedSelection) -> DynamicsFeedCollectionActions {
        let model = model, people = people, coordinator = coordinator, account = account
        let more: () -> Void = { Task { if account.isCurrent { await people.loadMoreRecentPeople() } } }
        return DynamicsFeedCollectionActions(
            onRefresh: {
                guard account.isCurrent, model.selection == selection else { return false }
                if DynamicsPrimaryTab(selection: selection) == .all {
                    async let recent: Void = people.refreshRecentPeople()
                    await model.refresh()
                    await recent
                } else {
                    await model.refresh()
                }
                return false
            },
            onNearEndAppear: {
                Task { if account.isCurrent, model.selection == selection { await model.load() } }
            },
            onOpenPost: { coordinator.navigate(to: .momentDetail($0)) },
            onOpenProfile: { coordinator.navigate(to: .userSpace($0)) },
            onOpenVideo: { coordinator.navigateToVideo($0) },
            onOpenArticle: { coordinator.navigate(to: .articleReader($0)) },
            onOpenLiveRoom: { coordinator.navigate(to: .liveRoom($0)) },
            onImageTap: { [weak self] item in
                guard let self, let page = self.page else { return }
                self.preview.show(item, from: page)
            },
            onRepost: { [weak page] item in
                guard account == .capture() else { return }
                guard account.loggedIn else { coordinator.presentLogin(); return }
                page?.repost(item)
            },
            onComment: { [weak self] item in
                guard account == .capture(), self?.page != nil else { return }
                if let id = item.idStr, !id.isEmpty {
                    MomentDetailSeedCache.seed(item, likeState: model.likeState(for: item))
                    coordinator.navigate(to: .momentDetail(id))
                } else {
                    self?.showComments(item)
                }
            },
            onLike: { item in
                guard account == .capture() else { return }
                guard account.loggedIn else { coordinator.presentLogin(); return }
                Task { if account.isCurrent { await model.toggleLike(for: item) } }
            },
            peopleHeaderActions: .init(
                onSelectAll: { [weak self] in self?.selectAuthor(nil) },
                onSelect: { [weak self] in self?.selectAuthor($0.mid) },
                onMore: { [weak self] in
                    self?.page?.showFollowing(catalog: people) { [weak self] in self?.selectAuthor($0) }
                },
                onLoadMore: more, onRetry: more
            ),
            onRetry: { Task { if account.isCurrent, model.selection == selection { await model.refresh() } } },
            onSignIn: { coordinator.presentLogin() }
        )
    }
}
