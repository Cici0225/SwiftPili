import UIKit

struct OfflinePlayerLayout: Equatable {
    struct Division: Equatable {
        let column: CGFloat
        let panel: CGFloat
        let leading: CGFloat
        let trailing: CGFloat
        let top: CGFloat
        let bottom: CGFloat

        init?(bounds: CGRect, safeArea: UIEdgeInsets, division: CGRect?, regular: Bool, rtl: Bool, folding: Bool = false) {
            guard let geometry = VideoDetailLayoutMetrics.dividedStage(
                bounds: bounds, safeArea: safeArea, division: division, regularWidth: regular, rtl: rtl, folding: folding
            ) else { return nil }
            column = geometry.columnWidth
            panel = geometry.panelWidth
            leading = geometry.columnOriginX
            trailing = folding ? 12 : (rtl ? safeArea.left : safeArea.right) + DetailStageLayout.outerMargin
            top = safeArea.top + DetailStageLayout.outerMargin
            bottom = safeArea.bottom + DetailStageLayout.outerMargin
        }
    }

    private var bottomInset: CGFloat = 0
    let isSplit: Bool
    let playerSize: CGSize
    let primaryColumnWidth: CGFloat
    let metadataWidth: CGFloat
    let playerFrame: CGRect
    let isImmersive: Bool
    private let metadataOrigin: CGPoint

    var playerCornerRadius: CGFloat { isSplit ? DetailStageLayout.playerCornerRadius : 0 }

    // Both layers use leading coordinates. UIKit mirrors its panel in RTL.
    func metadataFrame(in bounds: CGRect, rightToLeft: Bool) -> CGRect {
        let x = rightToLeft && isSplit ? bounds.maxX - metadataOrigin.x - metadataWidth : bounds.minX + metadataOrigin.x
        let bottom = isSplit ? bottomInset : 0
        return CGRect(x: x, y: bounds.minY + metadataOrigin.y, width: metadataWidth,
                      height: max(0, bounds.height - metadataOrigin.y - bottom))
    }

    init(
        containerSize: CGSize,
        layoutContainerSize: CGSize,
        isRegularWidth: Bool,
        supportsPadSplit: Bool,
        isPortraitContent: Bool,
        isCondensed: Bool,
        videoAspectRatio: CGFloat? = nil,
        topSafeArea: CGFloat = 0,
        immersiveSize: CGSize? = nil
    ) {
        let reference = layoutContainerSize.width > 0 && layoutContainerSize.height > 0
            && layoutContainerSize.width.isFinite && layoutContainerSize.height.isFinite
            ? layoutContainerSize : containerSize
        let split = DetailSplitPolicy.usesSplit(
            isRegularWidth: isRegularWidth, supportsPadSplit: supportsPadSplit, containerSize: reference
        )
        self.init(containerSize: containerSize, isSplit: split, isPortraitContent: isPortraitContent,
                  isCondensed: isCondensed, videoAspectRatio: videoAspectRatio,
                  topSafeArea: topSafeArea, immersiveSize: immersiveSize)
    }

    init(
        containerSize: CGSize, isSplit: Bool, isPortraitContent: Bool, isCondensed: Bool,
        videoAspectRatio: CGFloat?, topSafeArea: CGFloat, immersiveSize: CGSize?,
        division: Division? = nil, hoverSplit: VideoDetailLayoutMetrics.HoverSplit? = nil,
        canvas: VideoDetailLayoutMetrics.Canvas = .init()
    ) {
        let safeWidth = containerSize.width.isFinite ? max(0, containerSize.width) : 0
        let safeHeight = containerSize.height.isFinite ? max(0, containerSize.height) : 0
        self.isSplit = isSplit && hoverSplit == nil && canvas.singlePane == nil
        if self.isSplit {
            isImmersive = false
            let usableWidth = max(0, safeWidth - canvas.leading - canvas.trailing)
            let margin = canvas.folding ? 12 : DetailStageLayout.outerMargin
            let gap = canvas.folding ? 12 : DetailStageLayout.columnGap
            let available = max(0, usableWidth - 2 * margin - gap)
            let panelWidth = division?.panel ?? floor(min(available, DetailStageLayout.panelWidth(containerWidth: usableWidth)))
            let columnWidth = division?.column ?? floor(available - panelWidth)
            let top = division?.top ?? (canvas.top + margin)
            bottomInset = division?.bottom ?? (canvas.bottom + margin)
            let columnHeight = max(0, safeHeight - top - bottomInset)
            primaryColumnWidth = columnWidth
            playerSize = columnHeight > 0 ? DetailStageLayout.videoBox(
                availableWidth: columnWidth,
                heightCap: columnHeight
            ) : .zero
            metadataWidth = panelWidth
            let leading = (division?.leading ?? (canvas.leading + margin)) + (columnWidth - playerSize.width) / 2
            playerFrame = CGRect(origin: CGPoint(x: leading, y: top), size: playerSize)
            let panelX = safeWidth - (division?.trailing ?? (canvas.trailing + margin)) - panelWidth
            metadataOrigin = CGPoint(x: panelX, y: max(top, canvas.panelClearance))
        } else {
            let top = topSafeArea.isFinite ? max(0, topSafeArea) : 0
            let inlineWidth = canvas.singlePane?.width ?? safeWidth
            let originX = canvas.singlePane?.minX ?? 0
            let height = hoverSplit?.playerHeight ?? DetailPlayerGeometry.dynamicInlineVideoHeight(
                containerWidth: inlineWidth,
                primaryColumnWidth: nil,
                containerHeight: safeHeight,
                topSafeArea: top,
                videoAspectRatio: videoAspectRatio,
                isPortraitFallback: isPortraitContent,
                isManuallyCondensed: isCondensed,
                isManualLockActive: isCondensed
            )
            primaryColumnWidth = inlineWidth
            playerSize = CGSize(width: inlineWidth, height: height)
            metadataWidth = inlineWidth
            metadataOrigin = CGPoint(x: originX, y: top + (hoverSplit?.contentStartOffset ?? height))
            if hoverSplit == nil, canvas.singlePane == nil, let immersiveSize,
               immersiveSize.width.isFinite, immersiveSize.height.isFinite,
               immersiveSize.width > 1, immersiveSize.height > 1 {
                isImmersive = true
                playerFrame = CGRect(origin: .zero, size: immersiveSize)
            } else {
                isImmersive = false
                playerFrame = CGRect(origin: CGPoint(x: originX, y: top), size: playerSize)
            }
        }
    }
}
