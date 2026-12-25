import Foundation

enum DynamicsPrimaryTab: String, Hashable, Sendable, CaseIterable {
	case all
	case video
	case bangumi
	case article
	case live

	init(selection: DynamicFeedSelection) {
		switch selection {
		case .category(.video): self = .video
		case .category(.bangumi): self = .bangumi
		case .category(.article): self = .article
		case .category(.live): self = .live
		case .category(.all), .people: self = .all
		}
	}

	var filter: DynamicsViewModel.FeedFilter {
		switch self {
		case .all: .all
		case .video: .video
		case .bangumi: .bangumi
		case .article: .article
		case .live: .live
		}
	}
}

@MainActor
enum DynamicsRootPage {
	static func make(_ input: ShellRootInput) -> ShellRootPage {
		ShellRootPage(DynamicsPageController()) { page, input in
			let environment = input.environment
			page.updatePage(
				account: DynamicsPageAccount.capture(),
				coordinator: input.coordinator,
				environment: CommentFeedContext().environment(environment, coordinator: input.coordinator),
				parentLink: environment.contentLinkContext,
				defersLinks: environment.contentLinkDefersToParent,
				reducesMotion: input.motion.reducesGeometry
			)
		}
	}
}
