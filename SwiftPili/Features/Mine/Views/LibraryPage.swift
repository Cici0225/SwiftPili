import UIKit

@MainActor
protocol LibraryPageSource {
    var page: LibraryPage { get }
    func loadOnAppearance() async
    func refresh() async
    func clearNotice(_ id: UUID)
}

@MainActor
final class LibraryPageTasks {
    private var load: Task<Void, Never>?
    private var expiration: Task<Void, Never>?
    private var noticeID: UUID?

    func appear(_ operation: @escaping @MainActor () async -> Void) {
        guard load == nil else { return }
        load = Task {
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    func disappear() {
        load?.cancel()
        load = nil
    }

    func updateNotice(_ id: UUID?, clear: @escaping @MainActor (UUID) -> Void) {
        guard noticeID != id else { return }
        expiration?.cancel()
        noticeID = id
        guard let id else { return }
        expiration = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            clear(id)
        }
    }

    func cancel() {
        disappear()
        expiration?.cancel()
        expiration = nil
        noticeID = nil
    }
}

@MainActor
struct LibraryPage {
    let sections: [MineLibraryRowSection]
    let state: LibraryPageState
    let loadingTitle: String
    let query: String
    let onSearch: (String) -> Void
    let toolbar: LibraryToolbar
    let notice: ToastMessage?
    let error: String?
    let clearError: () -> Void
    var history: LibraryPageHistoryHeader?
    var onNearEndAppear: (() -> Void)?
    let onRetry: () -> Void
    let onSelectItem: (MineRowID) -> Void
    var onSelectItemWithZoom: ((MineRowID, RouteZoomSource) -> Void)? = nil
    let makeMenu: (MineRowID, UIView?, LibraryPageController) -> UIMenu?
    var onSwipeDelete: ((MineRowID) -> Void)?

    func apply(to controller: LibraryPageController) {
        controller.configurePage(
            title: loadingTitle, query: query, onSearch: onSearch, toolbar: toolbar,
            notice: notice, error: error, clearError: clearError
        )
        let config = MineLibrarySectionedFeedConfig(
            sections: sections,
            placeholderCount: state.placeholderCount,
            placeholderLabel: String(format: String(localized: "Loading %@"), loadingTitle),
            footerState: state.footer,
            coverPresentation: CoverPresentationStore.shared.presentation,
            onNearEndAppear: onNearEndAppear,
            onFooterAction: onRetry,
            onSelectItem: { [weak controller] id in
                if let onSelectItemWithZoom {
                    onSelectItemWithZoom(id, controller?.zoomSource(for: id) ?? .none)
                } else {
                    onSelectItem(id)
                }
            },
            makeTrailingMenu: { [weak controller] id, source in
                guard let controller else { return nil }
                return makeMenu(id, source, controller)
            },
            makeContextMenu: { [weak controller] id in
                guard let controller else { return nil }
                return makeMenu(id, nil, controller)
            },
            onSwipeDelete: onSwipeDelete
        )
        controller.update(config: config, state: state, history: history, accent: .biliAccent)
    }
}
