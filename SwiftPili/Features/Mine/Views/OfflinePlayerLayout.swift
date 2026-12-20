import UIKit

struct OfflinePlayerLayout: Equatable {
	struct Division: Equatable {
		let geometry: DetailStageLayout.Geometry
		let trailing: CGFloat
		let top: CGFloat
		let bottom: CGFloat

		init?(bounds: CGRect, safeArea: UIEdgeInsets, division: CGRect?, regular: Bool, rtl: Bool, folding: Bool = false) {
			guard let geometry = VideoDetailLayoutMetrics.dividedStage(
				bounds: bounds, safeArea: safeArea, division: division, regularWidth: regular, rtl: rtl, folding: folding
			) else { return nil }
			self.geometry = geometry
			trailing = folding ? 12 : (rtl ? safeArea.left : safeArea.right) + DetailStageLayout.outerMargin
			top = safeArea.top
			bottom = safeArea.bottom
		}
	}

	let presentation: DetailStagePresentation?
	let geometry: DetailStageLayout.Geometry?
	let playerSize: CGSize
	let playerFrame: CGRect
	let isImmersive: Bool
	let usesCoverSideRail: Bool
	let containerSize: CGSize
	private let canvas: VideoDetailLayoutMetrics.Canvas
	private let compactSideInsets: UIEdgeInsets
	private let division: Division?
	private let top: CGFloat
	private let expandedInset: CGFloat
	private let visibleInset: CGFloat

	var isSplit: Bool { presentation != nil }
	var playerCornerRadius: CGFloat { isSplit ? DetailStageLayout.playerCornerRadius : 0 }

	func columnLayout(hasPlaylist: Bool) -> VideoDetailColumnController.Layout {
		if let presentation, let geometry {
			return .init(presentation: presentation, geometry: geometry, containerHeight: containerSize.height,
						 bottomInset: division?.bottom ?? canvas.bottom, hasPlaylist: hasPlaylist)
		}
		return .init(compactTop: top, expandedInset: expandedInset, visibleInset: visibleInset,
					 bottomInset: canvas.bottom, hasPlaylist: hasPlaylist,
					 compactSideInsets: compactSideInsets, usesCoverSideRail: usesCoverSideRail)
	}

	func metadataFrame(in bounds: CGRect, rightToLeft: Bool) -> CGRect {
		var frame = bounds
		if isSplit { frame = bounds.inset(by: UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0)) }
		if let pane = canvas.singlePane {
			frame.origin.x += pane.minX
			frame.size.width = pane.width
		}
		return columnLayout(hasPlaylist: false).frame(in: frame, rtl: rightToLeft)
	}

	func companionFrame(in bounds: CGRect, rightToLeft: Bool) -> CGRect {
		guard presentation == .stage, let geometry else { return .zero }
		let margin = canvas.folding ? 12 : DetailStageLayout.outerMargin
		let trailing = division?.trailing ?? (canvas.trailing + margin)
		let panelX = rightToLeft ? bounds.minX + trailing : bounds.maxX - trailing - geometry.panelWidth
		let panelY = max(top + margin, canvas.panelClearance)
		let bottom = (division?.bottom ?? canvas.bottom) + margin
		return CGRect(x: panelX, y: bounds.minY + panelY, width: geometry.panelWidth,
					  height: max(0, bounds.height - panelY - bottom))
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
		canvas: VideoDetailLayoutMetrics.Canvas = .init(), scrollOffset: CGFloat = 0,
		wide: (presentation: DetailStagePresentation, geometry: DetailStageLayout.Geometry)? = nil,
		duoCoverBleedRatio: Double = 1.0
	) {
		let safeWidth = containerSize.width.isFinite ? max(0, containerSize.width) : 0
		let safeHeight = containerSize.height.isFinite ? max(0, containerSize.height) : 0
		self.containerSize = CGSize(width: safeWidth, height: safeHeight)
		self.canvas = canvas
		self.division = division
		if isSplit && hoverSplit == nil && canvas.singlePane == nil {
			let mode = division == nil ? wide?.presentation ?? .stage : .stage
			presentation = mode
			let stage: DetailStageLayout.Geometry
			if let resolved = division?.geometry ?? wide?.geometry {
				stage = resolved
			} else {
				var fallback = DetailStageLayout.geometry(for: mode, containerSize: CGSize(
					width: safeWidth - canvas.leading - canvas.trailing, height: safeHeight - canvas.top - canvas.bottom
				), folding: canvas.folding)
				fallback.columnOriginX += canvas.leading
				fallback.playerOriginX += canvas.leading
				stage = fallback
			}
			geometry = stage
			isImmersive = false
			usesCoverSideRail = false
			compactSideInsets = .zero
			top = division?.top ?? canvas.top
			playerSize = stage.playerSize
			playerFrame = CGRect(origin: CGPoint(x: stage.playerOriginX, y: top + DetailStageLayout.topMargin(for: mode)),
								 size: playerSize)
			expandedInset = 0
			visibleInset = 0
		} else {
			presentation = nil
			geometry = nil
			top = topSafeArea.isFinite ? max(0, topSafeArea) : 0
			let coverInsets = canvas.coverPlayerInsets(bleedRatio: duoCoverBleedRatio)
			let width = max(0, (canvas.singlePane?.width ?? safeWidth) - coverInsets.left - coverInsets.right)
			let height = hoverSplit?.playerHeight ?? DetailPlayerGeometry.dynamicInlineVideoHeight(
				containerWidth: width, containerHeight: safeHeight, topSafeArea: top,
				videoAspectRatio: videoAspectRatio, isPortraitFallback: isPortraitContent,
				scrollOffset: scrollOffset, isManuallyCondensed: isCondensed, isManualLockActive: isCondensed
			)
			playerSize = CGSize(width: width, height: height)
			let expanded = DetailPlayerGeometry.expandedVideoHeight(
				containerWidth: width, containerHeight: safeHeight, topSafeArea: top,
				videoAspectRatio: videoAspectRatio, isPortraitFallback: isPortraitContent
			)
			func inset(_ height: CGFloat) -> CGFloat {
				let pinned = hoverSplit?.contentStartOffset
					?? DetailPlayerGeometry.pinnedHeaderHeight(videoHeight: height, isFullscreen: false)
				return pinned + DetailPlayerGeometry.contentTopGap
			}
			expandedInset = inset(expanded)
			visibleInset = inset(height)
			if hoverSplit == nil, canvas.singlePane == nil, let immersiveSize,
			   immersiveSize.width.isFinite, immersiveSize.height.isFinite,
			   immersiveSize.width > 1, immersiveSize.height > 1 {
				isImmersive = true
				usesCoverSideRail = false
				compactSideInsets = .zero
				playerFrame = CGRect(origin: .zero, size: immersiveSize)
			} else {
				isImmersive = false
				let sideRail = hoverSplit == nil
					&& canvas.usesCoverSideRail(mode: duoCoverBleedRatio < 0.5 ? .sideRail : .fullWidth)
				usesCoverSideRail = sideRail
				compactSideInsets = sideRail ? coverInsets : .zero
				playerFrame = CGRect(origin: CGPoint(x: canvas.singlePane?.minX ?? coverInsets.left, y: top), size: playerSize)
			}
		}
	}
}
