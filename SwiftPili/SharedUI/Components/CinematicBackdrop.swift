import Foundation

struct CinematicBackdropMaskStop: Equatable, Sendable {
    let location: CGFloat
    let opacity: Double
}

struct CinematicBackdropEnvelope: Equatable, Sendable {
    let height: CGFloat
    let playerTopFraction: CGFloat
    let playerCenterFraction: CGFloat
    let playerBottomFraction: CGFloat
    let radialCenterY: CGFloat
    let radialRadiusX: CGFloat
    let radialRadiusY: CGFloat
    let verticalStops: [CinematicBackdropMaskStop]
    let radialStops: [CinematicBackdropMaskStop]

    static let unifiedBlurRadius: CGFloat = 30
    static let postPlayerDecayProgresses: [CGFloat] = [
        0.12, 0.24, 0.36, 0.50, 0.64, 0.76, 0.86, 0.94, 1.0
    ]

    static func make(
        for size: CGSize,
        safeTop: CGFloat,
        inlinePlayerHeight: CGFloat?
    ) -> CinematicBackdropEnvelope {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return makeResolved(
                width: 390,
                height: 520,
                playerTopFraction: 0.10,
                playerBottomFraction: 0.50
            )
        }

        let clampedSafeTop = safeTop.isFinite ? max(0, min(safeTop, size.height * 0.35)) : 48
        let candidateHeight = (inlinePlayerHeight ?? 0).isFinite ? max(0, inlinePlayerHeight ?? 0) : 0

        if size.height > size.width {
            let playerHeight = min(size.height * 0.78, max(size.width * 9.0 / 16.0, candidateHeight))
            let remainingBelow = max(0, size.height - clampedSafeTop - playerHeight)
            let bleedBelow = min(
                remainingBelow,
                max(280, min(size.height * 0.56, playerHeight * 1.45))
            )
            let totalHeight = min(size.height, max(1, clampedSafeTop + playerHeight + bleedBelow))
            let topFrac = min(0.24, max(0.04, clampedSafeTop / totalHeight))
            let bottomFrac = min(0.84, max(topFrac + 0.22, (clampedSafeTop + playerHeight) / totalHeight))
            return makeResolved(
                width: size.width,
                height: totalHeight,
                playerTopFraction: topFrac,
                playerBottomFraction: bottomFrac
            )
        }

        let landscapeHeight = size.height
        let topFrac: CGFloat
        let bottomFrac: CGFloat
        if candidateHeight > 0 {
            let playerHeight = min(landscapeHeight * 0.72, candidateHeight)
            topFrac = min(0.20, max(0.04, clampedSafeTop / landscapeHeight))
            bottomFrac = min(0.76, max(topFrac + 0.24, (clampedSafeTop + playerHeight) / landscapeHeight))
        } else {
            topFrac = 0.06
            bottomFrac = 0.62
        }
        return makeResolved(
            width: size.width,
            height: landscapeHeight,
            playerTopFraction: topFrac,
            playerBottomFraction: bottomFrac
        )
    }

    static func verticalMaskStops(
        playerTopFraction: CGFloat,
        playerBottomFraction: CGFloat
    ) -> [CinematicBackdropMaskStop] {
        let clampedTop = min(0.45, max(0.02, playerTopFraction))
        let clampedBottom = min(0.88, max(clampedTop + 0.10, playerBottomFraction))
        let playerBottomOpacity = 0.90
        let decaySpan = max(0.001, 1.0 - clampedBottom)

        var stops: [CinematicBackdropMaskStop] = [
            CinematicBackdropMaskStop(location: 0.0, opacity: 0.78),
            CinematicBackdropMaskStop(location: clampedTop, opacity: 0.96),
            CinematicBackdropMaskStop(location: clampedBottom, opacity: playerBottomOpacity)
        ]

        for progress in postPlayerDecayProgresses {
            let location = progress >= 1.0 ? 1.0 : clampedBottom + decaySpan * progress
            let opacity: Double
            if progress >= 1.0 {
                opacity = 0.0
            } else {
                let cosine = 0.5 * (1.0 + cos(Double.pi * Double(progress)))
                opacity = playerBottomOpacity * pow(cosine, 1.6)
            }
            stops.append(CinematicBackdropMaskStop(location: location, opacity: opacity))
        }

        return stops
    }

    static func radialMaskStops() -> [CinematicBackdropMaskStop] {
        [
            CinematicBackdropMaskStop(location: 0.00, opacity: 1.00),
            CinematicBackdropMaskStop(location: 0.35, opacity: 0.98),
            CinematicBackdropMaskStop(location: 0.52, opacity: 0.86),
            CinematicBackdropMaskStop(location: 0.66, opacity: 0.62),
            CinematicBackdropMaskStop(location: 0.78, opacity: 0.34),
            CinematicBackdropMaskStop(location: 0.87, opacity: 0.13),
            CinematicBackdropMaskStop(location: 0.93, opacity: 0.032),
            CinematicBackdropMaskStop(location: 0.97, opacity: 0.004),
            CinematicBackdropMaskStop(location: 1.00, opacity: 0.00)
        ]
    }

    func evaluatedVerticalOpacity(at fraction: CGFloat) -> Double {
        Self.interpolate(stops: verticalStops, at: fraction)
    }

    func evaluatedCenterlineOpacity(at fraction: CGFloat) -> Double {
        let clamped = min(1.0, max(0.0, fraction))
        let vertical = evaluatedVerticalOpacity(at: clamped)
        let y = clamped * height
        let normalizedRadial = abs(y - radialCenterY) / max(1, radialRadiusY)
        let radial = Self.interpolate(stops: radialStops, at: normalizedRadial)
        return vertical * radial
    }

    private static func makeResolved(
        width: CGFloat,
        height: CGFloat,
        playerTopFraction: CGFloat,
        playerBottomFraction: CGFloat
    ) -> CinematicBackdropEnvelope {
        let centerFrac = (playerTopFraction + playerBottomFraction) * 0.5
        let radialCenterY = height * centerFrac
        let distanceToBottom = max(1, height - radialCenterY)
        let radialRadiusX = max(width * 0.92, distanceToBottom * 0.85)
        let radialRadiusY = distanceToBottom * 0.98
        return CinematicBackdropEnvelope(
            height: height,
            playerTopFraction: playerTopFraction,
            playerCenterFraction: centerFrac,
            playerBottomFraction: playerBottomFraction,
            radialCenterY: radialCenterY,
            radialRadiusX: radialRadiusX,
            radialRadiusY: radialRadiusY,
            verticalStops: verticalMaskStops(
                playerTopFraction: playerTopFraction,
                playerBottomFraction: playerBottomFraction
            ),
            radialStops: radialMaskStops()
        )
    }

    private static func interpolate(stops: [CinematicBackdropMaskStop], at value: CGFloat) -> Double {
        guard let first = stops.first else { return 0 }
        if value <= first.location { return first.opacity }
        guard let last = stops.last else { return first.opacity }
        if value >= last.location { return last.opacity }

        for index in 0..<(stops.count - 1) {
            let lhs = stops[index]
            let rhs = stops[index + 1]
            if value >= lhs.location && value <= rhs.location {
                let span = rhs.location - lhs.location
                guard span > 0 else { return rhs.opacity }
                let t = Double((value - lhs.location) / span)
                return lhs.opacity + (rhs.opacity - lhs.opacity) * t
            }
        }
        return last.opacity
    }
}

@MainActor
struct CinematicBackdrop {
    let coverURL: String?
    var player: PlayerViewModel?
    var ownerLease: PlayerOwnerLease?
    var isRouteActive = false

    private var isLiveAmbientEligible: Bool {
        guard isRouteActive, let player, let ownerLease else { return false }
        return player.isAmbientVideoLoaded(for: ownerLease)
            && player.ambientModeEnabled
            && ExperimentalSettingsPolicy.isAllowed(.ambient)
    }

    var sourceForDisplay: PlayerAmbientSource? {
        guard isLiveAmbientEligible, let player else { return nil }
        if let source = player.ambientSource {
            return source
        }
        guard let cover = coverURL.flatMap(PlayerAmbientStoryboardFrame.normalizedURL)
            ?? player.ambientCoverURL else { return nil }
        return PlayerAmbientSource(artwork: PlayerAmbientArtwork(url: cover), fallbackCover: cover)
    }
}
