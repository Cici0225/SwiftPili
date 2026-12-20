import Foundation

struct OfflinePlayerPageState {
	enum Unavailable: Equatable {
		case missing, invalidFiles
	}

	enum Stage: Equatable {
		case unavailable(Unavailable)
		case inline, immersive
	}

	// Keep finger tracking out of the session's observed page state. A metadata
	// refresh still reads the last offset if the aspect ratio arrives late.
	final class InlineScroll {
		private var downloadID: String?
		private var offset: CGFloat = 0
		private var scrolled = false

		func record(_ value: CGFloat, for id: String) {
			guard value.isFinite else { return }
			if downloadID != id { scrolled = false }
			downloadID = id
			offset = min(0, (value * 2).rounded() / 2)
			if offset < -4 { scrolled = true }
		}

		func offset(for id: String) -> CGFloat { downloadID == id ? offset : 0 }
		func hasScrolled(_ id: String) -> Bool { downloadID == id && scrolled }
	}

	private(set) var inlineScroll = InlineScroll()
	var assetValid = true
	private(set) var isImmersive: Bool
	private var collapsedDownloadID: String?
	private var departureImmersive: Bool?

	init(isImmersive: Bool) {
		self.isImmersive = isImmersive
	}

	func stage(hasItem: Bool, isSplit: Bool, isActive: Bool) -> Stage {
		guard hasItem else { return .unavailable(.missing) }
		guard assetValid else { return .unavailable(.invalidFiles) }
		// A departing route keeps its last appearance, but no longer owns paging.
		let fullBleed = isActive ? isImmersive : (departureImmersive ?? isImmersive)
		return !isSplit && fullBleed ? .immersive : .inline
	}

	mutating func routeChanged(wasActive: Bool, isActive: Bool, isSplit: Bool) {
		if isActive {
			departureImmersive = nil
		} else if wasActive && !isSplit {
			departureImmersive = isImmersive
		}
	}

	mutating func enterImmersive() {
		collapsedDownloadID = nil
		isImmersive = true
	}

	mutating func collapse(downloadID: String) {
		collapsedDownloadID = downloadID
		isImmersive = false
	}

	mutating func resetCollapse() {
		inlineScroll = InlineScroll()
		collapsedDownloadID = nil
	}

	func shouldPromote(
		downloadID: String, mode: PortraitVideoPresentationMode, isSplit: Bool,
		compactFraming: Bool, aspectRatio: CGFloat?, portraitFallback: Bool
	) -> Bool {
		assetValid && PortraitImmersiveStagePolicy.shouldPromoteAfterMetadataLoad(
			mode: mode,
			isWideLayout: isSplit,
			usesCompactFraming: compactFraming,
			isAlreadyImmersive: isImmersive,
			userCollapsedCurrentVideo: collapsedDownloadID == downloadID,
			userHasScrolledInline: inlineScroll.hasScrolled(downloadID),
			aspectRatio: aspectRatio,
			isPortraitFallback: portraitFallback
		)
	}
}
