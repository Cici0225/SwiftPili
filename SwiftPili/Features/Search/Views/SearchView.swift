import SwiftData

@MainActor
enum SearchRootPage {
    static func make(_ input: ShellRootInput) -> ShellRootPage {
        let page = SearchPageController(model: SearchViewModel(), coordinator: input.coordinator,
                                        modelContext: input.environment.modelContext)
        // The root navigation bar can disappear during sidebar and size-class changes.
        // Keep the field in the page for its entire lifetime, including while editing.
        return ShellRootPage(page, update: { _, _ in })
    }
}

@MainActor
enum SearchRoutePage {
    static func make(_ input: NativeRouteInput, type: SearchType, keyword: String?) -> NativeRoutePage {
        let page = SearchPageController(
            model: SearchViewModel(initialType: type),
            coordinator: input.coordinator,
            initialKeyword: keyword,
            modelContext: input.environment.modelContext
        )
        return NativeRoutePage(page, update: { page, _ in page.placeSearchInNavigationBar(true) })
    }
}
