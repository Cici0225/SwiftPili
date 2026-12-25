import Observation
import UIKit

@MainActor
private extension DynamicsFeedSnapshot {
	/// Snapshot for one author page (or a single-feed tab). The people rail
	/// is pinned outside the pager, so pages never carry a people header.
	/// Non-current author pages show cached items when available and
	/// placeholders otherwise; landing on the page selects and loads it.
	static func makePage(
		selection: DynamicFeedSelection,
		viewModel: DynamicsViewModel,
		feedbackInline: Bool
	) -> DynamicsFeedSnapshot {
		let items = viewModel.displayedItems(for: selection)
		let isLoggedIn = AuthManager.shared.isLoggedIn
		let feedbackState: DynamicsEmptyFeedbackState = if !isLoggedIn {
			.signIn
		} else if items.isEmpty, let error = viewModel.displayedError(for: selection) {
			.error(selection == .category(.bangumi)
				? error + "\n" + String(localized: "This usually means the account isn't following any anime yet.")
				: error)
		} else if items.isEmpty, viewModel.displayedHasLoaded(for: selection) {
			.empty(selection)
		} else {
			.none
		}
		return DynamicsFeedSnapshot(
			items: items,
			itemsRevision: viewModel.itemsRevision,
			peopleHeader: nil,
			feedback: feedbackState,
			showsPaginationSpinner: viewModel.displayedIsLoading(for: selection) && !items.isEmpty,
			placeholderCount: (isLoggedIn && items.isEmpty && feedbackState == .none) ? 6 : 0,
			feedbackInline: feedbackInline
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
		if tab != .all { return .category(tab.filter) }
		if current == .all { mid = nil }
		return allSelection
	}

	/// Explicit author set for swipe navigation: never toggles back to all.
	@MainActor mutating func setAuthor(_ next: Int?) -> DynamicFeedSelection {
		mid = next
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
	/// Author pager sequence (all-authors first, then recent people).
	/// Frozen between rebuilds so marking an author viewed (which can
	/// reorder the rail under unread-first sorting) never reshuffles pages
	/// mid-browse; newcomers append, vanished authors drop out.
	private var pagerMIDs: [Int?] = []
	private var pagerSortOrder: DynamicsUpSortOrder?
	private var pagerNeedsRebuild = true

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
		let (header, picker, content, accent) = withObservationTracking {
			let selection = model.selection
			let tab = DynamicsPrimaryTab(selection: selection)
			let header = DynamicsPageHeader(
				activeTab: tab, showsCompose: account.loggedIn && DynamicsPageHeader.inlineCompose(
					idiom: page.traitCollection.userInterfaceIdiom, regular: traits.horizontalSizeClass == .regular
				),
				tags: account.loggedIn && tab == .all && author.mid == nil ? groups.tags : [],
				selectedTag: groups.selectedTag, loading: groups.isLoadingMembers,
				showsSort: account.loggedIn && tab == .all,
				sortOrder: people.sortOrder,
				onSelectTab: { [weak self] in self?.selectTab($0) },
				onSelectGroup: { [weak self] in self?.selectGroup($0) },
				onSelectSort: { [weak self] in self?.people.sortOrder = $0 },
				onCompose: { [weak page] in page?.compose() }
			)
			let picker = DynamicsFollowingPickerState(catalog: people, selectedMID: selection.authorMID)
			let content: DynamicsPageContent
			if account.loggedIn, tab == .all {
				let rail = DynamicsPeopleHeaderState(
					people: people.sortedRecentPeople,
					selectedMID: selection.authorMID,
					selectedPerson: people.person(for: selection.authorMID),
					viewingPersonName: nil,
					isLoading: people.isLoadingRecent,
					hasLoaded: people.recentHasLoaded,
					hasMore: people.recentHasMore,
					failure: people.recentFailure,
					usesAccessibilityLayout: traits.dynamicTypeSize.isAccessibilityCategory
				)
				let sequence = reconcilePagerSequence(
					railMIDs: rail.people.map(\.mid), currentMID: selection.authorMID)
				let pages = sequence.map { mid -> DynamicsAuthorPageContent in
					let pageSelection: DynamicFeedSelection = mid.map { .people(authorMID: $0) } ?? .category(.all)
					return DynamicsAuthorPageContent(
						mid: mid,
						snapshot: .makePage(selection: pageSelection, viewModel: model, feedbackInline: true),
						actions: actions(for: pageSelection),
						onOpenURL: { [weak self] in self?.openURL($0, selection: pageSelection) }
					)
				}
				content = DynamicsPageContent(
					rail: rail,
					railActions: peopleActions(),
					authorPages: pages,
					currentAuthorIndex: sequence.firstIndex(of: selection.authorMID) ?? 0,
					onAuthorPageSettled: { [weak self] in self?.authorPageSettled($0) },
					interactionStore: model.interactions
				)
			} else {
				content = DynamicsPageContent(
					singleSnapshot: .makePage(selection: selection, viewModel: model, feedbackInline: false),
					singleActions: actions(for: selection),
					singleOnOpenURL: { [weak self] in self?.openURL($0, selection: selection) },
					interactionStore: model.interactions
				)
			}
			return (header, picker, content, UIColor.biliAccent)
		} onChange: { [weak self] in
			Task { @MainActor in
				guard let self, self.revision == current else { return }
				self.render()
			}
		}
		page.setRefresh(actions(for: model.selection).onRefresh)
		page.updateAccount(account, model: model, picker: picker)
		page.render(header, accent: accent, reduceTransparency: traits.accessibilityReduceTransparency,
					content: content)
		page.didFinishHostUpdate()
	}

	/// Keeps the pager sequence stable while browsing: rebuilds only on
	/// sort changes, tab re-entry and pull-to-refresh; otherwise newcomers
	/// (load-more, refresh additions) append and vanished authors drop out,
	/// except the current author, whose page must always exist.
	private func reconcilePagerSequence(railMIDs: [Int], currentMID: Int?) -> [Int?] {
		if pagerNeedsRebuild || pagerSortOrder != people.sortOrder || pagerMIDs.isEmpty {
			var seen = Set<Int>()
			pagerMIDs = [nil] + railMIDs.filter { seen.insert($0).inserted }.map(Optional.some)
			pagerSortOrder = people.sortOrder
			pagerNeedsRebuild = false
		} else {
			let railSet = Set(railMIDs)
			pagerMIDs.removeAll { mid in
				guard let mid else { return false }
				return mid != currentMID && !railSet.contains(mid)
			}
			for mid in railMIDs where !pagerMIDs.contains(mid) {
				pagerMIDs.append(mid)
			}
		}
		// Author chosen from the full following picker may not be in the
		// recent rail; give them a transient page next to all-authors.
		if let currentMID, !pagerMIDs.contains(currentMID) {
			pagerMIDs.insert(currentMID, at: 1)
		}
		return pagerMIDs
	}

	private func selectGroup(_ tag: RelationTag?) {
		groupTask?.cancel()
		groupTask = Task { [groups, model, account] in
			guard !Task.isCancelled, account.isCurrent else { return }
			await groups.selectTag(tag) { if account.isCurrent { model.activeFollowGroupMIDs = $0 } }
		}
	}

	private func selectTab(_ tab: DynamicsPrimaryTab) {
		let current = DynamicsPrimaryTab(selection: model.selection)
		// Re-entering All re-syncs the pager sequence with the rail order.
		if tab == .all, current != .all { pagerNeedsRebuild = true }
		select(author.selectTab(tab, from: current))
	}

	private func selectAuthor(_ mid: Int?) {
		if let mid { people.markAuthorViewed(mid) }
		let target = author.selectAuthor(mid)
		select(target)
	}

	private func setAuthorExplicit(_ mid: Int?) {
		if let mid { people.markAuthorViewed(mid) }
		select(author.setAuthor(mid))
	}

	/// The author pager settled on a page: select that author explicitly
	/// (never toggles), loading their feed if it was not cached yet.
	private func authorPageSettled(_ mid: Int?) {
		guard DynamicsPrimaryTab(selection: model.selection) == .all,
			  mid != model.selection.authorMID || author.mid != mid else { return }
		setAuthorExplicit(mid)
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

	private func peopleActions() -> UIKitDynamicsPeopleHeaderActions {
		let people = people, account = account
		let more: () -> Void = { Task { if account.isCurrent { await people.loadMoreRecentPeople() } } }
		return UIKitDynamicsPeopleHeaderActions(
			onSelectAll: { [weak self] in self?.selectAuthor(nil) },
			onSelect: { [weak self] in self?.selectAuthor($0.mid) },
			onMore: { [weak self] in
				self?.page?.showFollowing(catalog: people) { [weak self] in self?.selectAuthor($0) }
			},
			onLoadMore: more, onRetry: more
		)
	}

	private func actions(for selection: DynamicFeedSelection) -> DynamicsFeedCollectionActions {
		let model = model, people = people, coordinator = coordinator, account = account
		return DynamicsFeedCollectionActions(
			onRefresh: { [weak self] in
				guard account.isCurrent, model.selection == selection else { return false }
				if DynamicsPrimaryTab(selection: selection) == .all {
					async let recent: Void = people.refreshRecentPeople()
					await model.refresh()
					await recent
					// Fresh rail order becomes the pager sequence.
					if account.isCurrent {
						self?.pagerNeedsRebuild = true
						self?.render()
					}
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
			onOpenLiveRoomWithZoom: { coordinator.navigate(to: .liveRoom($0, zoom: $1)) },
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
			peopleHeaderActions: peopleActions(),
			onRetry: { Task { if account.isCurrent, model.selection == selection { await model.refresh() } } },
			onSignIn: { coordinator.presentLogin() }
		)
	}
}
