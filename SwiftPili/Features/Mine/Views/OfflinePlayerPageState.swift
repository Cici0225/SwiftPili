import Foundation

struct OfflinePlayerPageState {
    enum Unavailable: Equatable {
        case missing, invalidFiles
    }

    enum Stage: Equatable {
        case unavailable(Unavailable)
        case inline, immersive
    }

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
            userHasScrolledInline: false,
            aspectRatio: aspectRatio,
            isPortraitFallback: portraitFallback
        )
    }
}
