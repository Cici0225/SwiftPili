import Observation
import SwiftUI
import UIKit

struct HitDanmakuBullet: Equatable, Sendable {
    let elem: DanmakuElem
    let displayText: String
    let anchorRectInOverlay: CGRect
}

enum DanmakuReportReason: Int, CaseIterable, Identifiable, Sendable {
    case spoiler = 8
    case spamAd = 6
    case abuse = 4
    case offTopic = 10

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .spoiler: String(localized: "Spoiler")
        case .spamAd: String(localized: "Spam / Ad")
        case .abuse: String(localized: "Abuse")
        case .offTopic: String(localized: "Off-topic")
        }
    }
}

@MainActor
@Observable
final class DanmakuTapCoordinator {
    static let shared = DanmakuTapCoordinator()

    private struct WeakRenderer {
        weak var value: DanmakuRenderController?
    }

    var hasActiveSelection: Bool { selectedBullet != nil }
    private(set) var selectedBullet: HitDanmakuBullet?
    private(set) var selectedCid: Int?
    private(set) var selectedMode: PlayerMode = .vod
    private(set) var isLiked = false
    private(set) var isSubmittingLike = false
    private(set) var isSubmittingReport = false
    private(set) var toastMessage: String?
    private(set) var toastIsError = false

    @ObservationIgnored private var renderers: [WeakRenderer] = []
    @ObservationIgnored private weak var selectionRenderer: DanmakuRenderController?
    @ObservationIgnored private weak var boundPlayer: PlayerViewModel?
    @ObservationIgnored private var boundOwnerLease: PlayerOwnerLease?
    @ObservationIgnored private var pausedPlaybackForSelection = false
    @ObservationIgnored private var likedIdentityKeys: Set<String> = []
    @ObservationIgnored private var likedSessionGeneration: UUID = AuthManager.shared.sessionGeneration
    @ObservationIgnored private var autoDismissTask: Task<Void, Never>?
    @ObservationIgnored private var toastClearTask: Task<Void, Never>?

    static func hasValidServerDanmakuID(_ elem: DanmakuElem) -> Bool {
        guard let rawKey = elem.identityKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawKey.isEmpty else {
            return false
        }
        if elem.id > 0 { return true }
        let trimmedIdStr = elem.idStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIdStr.isEmpty else { return false }
        return rawKey.allSatisfy(\.isNumber) && rawKey.contains(where: { $0 != "0" })
    }

    var canLikeSelected: Bool {
        guard let bullet = selectedBullet, selectedMode == .vod, selectedCid != nil else {
            return false
        }
        return Self.hasValidServerDanmakuID(bullet.elem)
    }

    var canBlockSenderSelected: Bool {
        guard let bullet = selectedBullet else { return false }
        return !bullet.elem.midHash.isEmpty && !bullet.elem.isSelfSent
    }

    var canReportSelected: Bool {
        guard let bullet = selectedBullet, selectedMode == .vod, selectedCid != nil else {
            return false
        }
        return Self.hasValidServerDanmakuID(bullet.elem) && !bullet.elem.isSelfSent
    }

    func syncLikedSession(for generation: UUID = AuthManager.shared.sessionGeneration) {
        guard generation != likedSessionGeneration else { return }
        likedSessionGeneration = generation
        likedIdentityKeys.removeAll()
        isLiked = false
    }

    func recordLikedIdentityKeyForTesting(_ key: String) {
        likedIdentityKeys.insert(key)
    }

    func hasLikedIdentityKey(_ key: String) -> Bool {
        likedIdentityKeys.contains(key)
    }

    func cancelAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }

    func attachRenderer(_ renderer: DanmakuRenderController) {
        renderers.removeAll { $0.value == nil || $0.value === renderer }
        renderers.append(WeakRenderer(value: renderer))
    }

    func detachRenderer(_ renderer: DanmakuRenderController) {
        renderers.removeAll { $0.value == nil || $0.value === renderer }
        if selectionRenderer === renderer {
            dismiss(allowPlaybackResume: false)
        }
    }

    func dismissIfBound(to renderer: DanmakuRenderController, allowPlaybackResume: Bool = false) {
        if selectionRenderer === renderer {
            dismiss(allowPlaybackResume: allowPlaybackResume)
        }
    }

    func hitTestCandidate(at pointInDanmakuOverlay: CGPoint) -> HitDanmakuBullet? {
        guard let renderer = activeRenderer() else { return nil }
        return renderer.hitTestBullet(at: pointInDanmakuOverlay)
    }

    func presentCandidate(
        _ candidate: HitDanmakuBullet,
        cid: Int?,
        mode: PlayerMode,
        player: PlayerViewModel
    ) {
        syncLikedSession()
        cancelAutoDismiss()

        let samePlayer = boundPlayer === player && selectedBullet != nil
        if !samePlayer, let previousPlayer = boundPlayer {
            let shouldResumePrevious = pausedPlaybackForSelection
            let previousLease = boundOwnerLease
            pausedPlaybackForSelection = false
            boundOwnerLease = nil
            previousPlayer.setDanmakuPopoverHold(false)
            let ownerMatches = previousLease.map { previousPlayer.isCurrentOwner($0) } ?? true
            if shouldResumePrevious,
               ownerMatches,
               !previousPlayer.isPlaying,
               !previousPlayer.isPausedForRouteDeparture {
                previousPlayer.play()
            }
        }

        let renderer = activeRenderer()
        player.setDanmakuPopoverHold(true)
        if !samePlayer, mode.isSeekable, player.isPlaying {
            player.pause()
            pausedPlaybackForSelection = true
        }

        let resolvedCandidate: HitDanmakuBullet
        if let identityKey = candidate.elem.identityKey,
           let refreshedRect = renderer?.currentHitRect(forIdentityKey: identityKey) {
            resolvedCandidate = HitDanmakuBullet(
                elem: candidate.elem,
                displayText: candidate.displayText,
                anchorRectInOverlay: refreshedRect
            )
        } else {
            resolvedCandidate = candidate
        }

        selectedBullet = resolvedCandidate
        selectedCid = cid
        selectedMode = mode
        boundPlayer = player
        boundOwnerLease = player.currentOwnerLease
        selectionRenderer = renderer
        isSubmittingLike = false
        isSubmittingReport = false
        isLiked = resolvedCandidate.elem.identityKey.map { likedIdentityKeys.contains($0) } ?? false
    }

    func dismiss(allowPlaybackResume: Bool = true) {
        cancelAutoDismiss()
        guard selectedBullet != nil || boundPlayer != nil || pausedPlaybackForSelection else {
            return
        }
        let player = boundPlayer
        let ownerLease = boundOwnerLease
        let shouldResume = pausedPlaybackForSelection
        selectedBullet = nil
        selectedCid = nil
        selectionRenderer = nil
        boundPlayer = nil
        boundOwnerLease = nil
        pausedPlaybackForSelection = false
        isSubmittingLike = false
        isSubmittingReport = false

        if let player {
            player.setDanmakuPopoverHold(false)
            let ownerMatches = ownerLease.map { player.isCurrentOwner($0) } ?? true
            if allowPlaybackResume,
               shouldResume,
               ownerMatches,
               !player.isPlaying,
               !player.isPausedForRouteDeparture {
                player.play()
            }
        }
    }

    func performLike() {
        syncLikedSession()
        guard let bullet = selectedBullet,
              let cid = selectedCid,
              selectedMode == .vod,
              Self.hasValidServerDanmakuID(bullet.elem),
              let dmid = bullet.elem.identityKey,
              !isSubmittingLike else {
            return
        }
        guard AuthManager.shared.isLoggedIn else {
            showToast(String(localized: "Login required"), isError: true)
            return
        }

        let targetLike = !isLiked
        let targetBullet = bullet
        let expectedSession = AuthManager.shared.sessionGeneration
        isSubmittingLike = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DanmakuAPI.likeDanmaku(cid: cid, dmid: dmid, like: targetLike)
                guard AuthManager.shared.sessionGeneration == expectedSession else {
                    self.syncLikedSession()
                    self.isSubmittingLike = false
                    return
                }
                if targetLike {
                    self.likedIdentityKeys.insert(dmid)
                } else {
                    self.likedIdentityKeys.remove(dmid)
                }
                if self.selectedBullet == targetBullet {
                    self.isLiked = targetLike
                    self.isSubmittingLike = false
                    if targetLike {
                        self.scheduleAutoDismiss(after: .milliseconds(650))
                    }
                }
                self.showToast(
                    targetLike ? String(localized: "Liked +1") : String(localized: "Like removed")
                )
            } catch let error as BiliError {
                if self.selectedBullet == targetBullet {
                    self.isSubmittingLike = false
                }
                switch error {
                case .apiError(let code, _) where code == 65006:
                    if AuthManager.shared.sessionGeneration == expectedSession {
                        self.likedIdentityKeys.insert(dmid)
                        if self.selectedBullet == targetBullet {
                            self.isLiked = true
                            self.scheduleAutoDismiss(after: .milliseconds(650))
                        }
                    }
                    self.showToast(String(localized: "Already liked"))
                case .authRequired:
                    self.showToast(String(localized: "Login required"), isError: true)
                default:
                    self.showToast(error.localizedDescription, isError: true)
                }
            } catch {
                if self.selectedBullet == targetBullet {
                    self.isSubmittingLike = false
                }
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func performCopy() {
        cancelAutoDismiss()
        guard let bullet = selectedBullet else { return }
        UIPasteboard.general.string = bullet.displayText
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(String(localized: "Copied"))
        dismiss()
    }

    func performBlockSender() {
        cancelAutoDismiss()
        guard let bullet = selectedBullet,
              !bullet.elem.midHash.isEmpty,
              !bullet.elem.isSelfSent else {
            return
        }
        let midHash = bullet.elem.midHash
        DanmakuRenderPreferences.addBlockedSenderHash(midHash)
        pruneAllRenderers { elem in
            elem.midHash.caseInsensitiveCompare(midHash) == .orderedSame
        }
        if AuthManager.shared.isLoggedIn {
            Task {
                _ = try? await DanmakuAPI.addUserFilter(type: .userHash, filter: midHash)
            }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showToast(String(localized: "Sender blocked"))
        dismiss()
    }

    func performBlockText() {
        cancelAutoDismiss()
        guard let bullet = selectedBullet else { return }
        let trimmed = bullet.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DanmakuRenderPreferences.addBlockedKeyword(trimmed)
        pruneMatchingKeyword(trimmed)
        if AuthManager.shared.isLoggedIn {
            Task {
                _ = try? await DanmakuAPI.addUserFilter(type: .keyword, filter: trimmed)
            }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showToast(String(localized: "Danmaku text blocked"))
        dismiss()
    }

    func pruneMatchingKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let needle = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        pruneAllRenderers { elem in
            let candidateText: String
            if elem.renderKind == .advanced, let script = DanmakuAdvancedScript.parse(elem.content) {
                candidateText = script.text
            } else {
                candidateText = elem.content
            }
            return candidateText
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .contains(needle)
        }
    }

    func performReport(reason: DanmakuReportReason) {
        cancelAutoDismiss()
        guard let bullet = selectedBullet,
              let cid = selectedCid,
              selectedMode == .vod,
              Self.hasValidServerDanmakuID(bullet.elem),
              let dmid = bullet.elem.identityKey,
              !bullet.elem.isSelfSent,
              !isSubmittingReport else {
            return
        }
        guard AuthManager.shared.isLoggedIn else {
            showToast(String(localized: "Login required"), isError: true)
            return
        }

        let targetBullet = bullet
        isSubmittingReport = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await DanmakuAPI.reportDanmaku(cid: cid, dmid: dmid, reason: reason.rawValue)
                if self.selectedBullet == targetBullet {
                    self.isSubmittingReport = false
                    self.dismiss()
                }
                self.showToast(String(localized: "Report submitted"))
            } catch let error as BiliError {
                if self.selectedBullet == targetBullet {
                    self.isSubmittingReport = false
                }
                switch error {
                case .authRequired:
                    self.showToast(String(localized: "Login required"), isError: true)
                default:
                    self.showToast(error.localizedDescription, isError: true)
                }
            } catch {
                if self.selectedBullet == targetBullet {
                    self.isSubmittingReport = false
                }
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func activeRenderer() -> DanmakuRenderController? {
        renderers.removeAll { $0.value == nil }
        if let mounted = renderers.reversed().first(where: {
            guard let renderer = $0.value else { return false }
            return renderer.container.superlayer != nil
                && renderer.container.bounds.width > 0
                && renderer.container.bounds.height > 0
        })?.value {
            return mounted
        }
        return renderers.last?.value
    }

    private func pruneAllRenderers(_ predicate: (DanmakuElem) -> Bool) {
        renderers.removeAll { $0.value == nil }
        for entry in renderers {
            entry.value?.removeMatching(predicate)
        }
    }

    private func showToast(_ message: String, isError: Bool = false) {
        toastClearTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.toastMessage = nil
                self.toastIsError = false
            }
        }
    }

    private func scheduleAutoDismiss(after delay: Duration) {
        autoDismissTask?.cancel()
        autoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.dismiss()
        }
    }
}

@MainActor
enum PlayerDanmakuTapOverlay {
    // Retained for legacy Track8DanmakuInteractionTests compatibility; runtime uses explicit topSafeInset.
    static func overlayTopOffset(
        viewportSize: CGSize,
        mode: PlayerMode,
        chromeInsets: PlayerChromeInsets
    ) -> CGFloat {
        let isPortraitViewport = viewportSize.height > viewportSize.width
        return (isPortraitViewport && mode != .live) ? max(0, chromeInsets.top) : 0
    }

    static func cardWidth(
        viewportWidth: CGFloat,
        chromeInsets: PlayerChromeInsets
    ) -> CGFloat {
        DanmakuPopoverView.cardWidth(viewportWidth: viewportWidth, chromeInsets: chromeInsets)
    }

    static func popoverCenter(
        anchorRectInStage: CGRect,
        cardSize: CGSize,
        viewportSize: CGSize,
        chromeInsets: PlayerChromeInsets,
        showsControls: Bool = false,
        isFullscreen: Bool = false,
        isPortraitImmersive: Bool = false
    ) -> CGPoint {
        DanmakuPopoverView.popoverCenter(anchorRectInStage: anchorRectInStage, cardSize: cardSize,
                                         viewportSize: viewportSize, chromeInsets: chromeInsets,
                                         showsControls: showsControls, isFullscreen: isFullscreen,
                                         isPortraitImmersive: isPortraitImmersive)
    }
}

extension DanmakuPopoverView {
    static func cardWidth(
        viewportWidth: CGFloat,
        chromeInsets: PlayerChromeInsets
    ) -> CGFloat {
        let sideMargin = max(12, chromeInsets.horizontal + 12)
        let available = max(180, viewportWidth - sideMargin * 2)
        return min(316, available)
    }

    static func popoverCenter(
        anchorRectInStage: CGRect,
        cardSize: CGSize,
        viewportSize: CGSize,
        chromeInsets: PlayerChromeInsets,
        showsControls: Bool = false,
        isFullscreen: Bool = false,
        isPortraitImmersive: Bool = false
    ) -> CGPoint {
        let isCompactHeight = viewportSize.height < 260
        let edgePad: CGFloat = isCompactHeight ? 8 : 12
        let sideMargin = max(edgePad, chromeInsets.horizontal + edgePad)

        let topControlsReserve: CGFloat
        if isPortraitImmersive {
            topControlsReserve = 52
        } else if showsControls {
            topControlsReserve = isFullscreen ? 54 : (isCompactHeight ? 38 : 46)
        } else {
            topControlsReserve = 0
        }

        let bottomControlsReserve: CGFloat
        if isPortraitImmersive {
            bottomControlsReserve = 108
        } else if showsControls {
            bottomControlsReserve = isFullscreen ? 86 : (isCompactHeight ? 48 : 58)
        } else {
            bottomControlsReserve = isCompactHeight ? 10 : 0
        }

        let topSafe = max(edgePad, chromeInsets.top + edgePad) + topControlsReserve
        let bottomSafe = max(edgePad, chromeInsets.bottom + edgePad) + bottomControlsReserve
        let gap: CGFloat = isCompactHeight ? 6 : 10

        let halfW = cardSize.width / 2
        let halfH = cardSize.height / 2

        let minX = sideMargin + halfW
        let maxX = max(minX, viewportSize.width - sideMargin - halfW)
        let clampedX = min(maxX, max(minX, anchorRectInStage.midX))

        let clampedMaxY = max(halfH + 4, viewportSize.height - bottomSafe - halfH)
        let clampedMinY = min(clampedMaxY, topSafe + halfH)

        let preferredAboveY = anchorRectInStage.minY - gap - halfH
        let preferredBelowY = anchorRectInStage.maxY + gap + halfH
        let targetY: CGFloat
        if preferredAboveY >= clampedMinY, preferredAboveY <= clampedMaxY {
            targetY = preferredAboveY
        } else if preferredBelowY <= clampedMaxY, preferredBelowY >= clampedMinY {
            targetY = preferredBelowY
        } else {
            let aboveOverlap = max(0, (clampedMinY + halfH) - anchorRectInStage.minY)
            let belowOverlap = max(0, anchorRectInStage.maxY - (clampedMaxY - halfH))
            targetY = aboveOverlap <= belowOverlap ? clampedMinY : clampedMaxY
        }

        return CGPoint(x: clampedX, y: min(clampedMaxY, max(clampedMinY, targetY)))
    }
}

extension DanmakuPopoverView {
    func bind(player: PlayerViewModel, chromeInsets: PlayerChromeInsets, topSafeInset: CGFloat,
              fullscreen: Bool, immersive: Bool, accent: UIColor, reduceTransparency: Bool,
              reduceMotion: Bool, animated: Bool) {
        observeDisplay(animated: animated) { [weak self] animate in
            guard let self else { return }
            let display = self.snapshot(player: player, chromeInsets: chromeInsets, topSafeInset: topSafeInset,
                                        isFullscreen: fullscreen, isPortraitImmersive: immersive)
            self.bindActions(display)
            self.configure(display, accent: accent, reduceTransparency: reduceTransparency,
                           reduceMotion: reduceMotion, animated: animate)
        }
    }

    private func snapshot(player: PlayerViewModel, chromeInsets: PlayerChromeInsets, topSafeInset: CGFloat,
                          isFullscreen: Bool, isPortraitImmersive: Bool) -> DanmakuPopoverDisplay {
        let coordinator = DanmakuTapCoordinator.shared
        let selection = coordinator.selectedBullet.map { bullet in
            DanmakuPopoverSelection(
                bullet: bullet, cid: coordinator.selectedCid, mode: coordinator.selectedMode,
                liked: coordinator.isLiked, likeEnabled: coordinator.canLikeSelected && !coordinator.isSubmittingLike,
                blockSenderEnabled: coordinator.canBlockSenderSelected, canReport: coordinator.canReportSelected
            )
        }
        return DanmakuPopoverDisplay(
            selection: selection, message: coordinator.toastMessage, isError: coordinator.toastIsError,
            chromeInsets: chromeInsets, topSafeInset: topSafeInset, showsControls: player.showControls,
            isFullscreen: isFullscreen, isPortraitImmersive: isPortraitImmersive
        )
    }

    private func bindActions(_ display: DanmakuPopoverDisplay) {
        onAction = { [selection = display.selection] action in
            let coordinator = DanmakuTapCoordinator.shared
            guard let selection, coordinator.selectedBullet == selection.bullet,
                  coordinator.selectedCid == selection.cid, coordinator.selectedMode == selection.mode else { return }
            switch action {
            case .dismiss: coordinator.dismiss()
            case .like: coordinator.performLike()
            case .copy: coordinator.performCopy()
            case .blockSender: coordinator.performBlockSender()
            case .openMenu: coordinator.cancelAutoDismiss()
            case .blockText: coordinator.performBlockText()
            case .report(let reason): coordinator.performReport(reason: reason)
            }
        }
    }
}
