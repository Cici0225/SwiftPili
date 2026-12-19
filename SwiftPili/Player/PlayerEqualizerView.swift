import Observation
import UIKit

struct PlayerEqualizerDrawerRequest: Identifiable, Equatable {
    let id: UUID
    let identity: PlayerEqualizerPresentationIdentity
    let access: ExperimentalAccessReceipt
    let screenLease: PlayerOwnerLease
    let receipt: PlayerPresentationReceipt?
    let hostIdentity: UUID?

    init(
        id: UUID = UUID(),
        identity: PlayerEqualizerPresentationIdentity,
        access: ExperimentalAccessReceipt,
        screenLease: PlayerOwnerLease,
        receipt: PlayerPresentationReceipt?,
        hostIdentity: UUID?
    ) {
        self.id = id
        self.identity = identity
        self.access = access
        self.screenLease = screenLease
        self.receipt = receipt
        self.hostIdentity = hostIdentity
    }
}

enum PlayerEqualizerDisplay {
    static func gainLabel(_ gain: Float) -> String { String(format: "%+.1f dB", gain) }

    static func frequencyLabel(_ frequency: Float) -> String {
        if frequency >= 1_000 { return String(format: "%.0f kHz", frequency / 1_000) }
        return String(format: "%g Hz", frequency)
    }

    static func presetLabel(_ id: String) -> String {
        switch id {
        case "bass": String(localized: "Bass")
        case "vocal": String(localized: "Vocal")
        case "treble": String(localized: "Treble")
        case "custom": String(localized: "Custom")
        default: String(localized: "Flat")
        }
    }

    static func summary(for configuration: PlayerEqualizerConfiguration) -> String {
        guard configuration.enabled else { return String(localized: "Off") }
        return presetLabel(configuration.presetID)
    }

    static func statusLabel(_ status: PlayerEqualizerStatus) -> String {
        switch status {
        case .retainedNoGraph: String(localized: "Saved for Playback")
        case .pendingNativeAccess: String(localized: "Pending Audio Update")
        case .configuredCurrentGraph: String(localized: "Configured")
        case .bypassed: String(localized: "Bypassed")
        case .unsupported: String(localized: "Equalizer Unavailable")
        case .failed: String(localized: "Audio Update Failed")
        }
    }
}

enum PlayerMoreTriggerStyle {
    case playerChrome
    case portraitFeather
}

@MainActor
@Observable
final class PlayerMorePanelController {
    enum Panel: Identifiable {
        case subtitles(UUID)
        case gif(PlayerMoreGIFCreatorRequest)

        case equalizer(PlayerEqualizerDrawerRequest)
        case enhancement(PlayerVideoEnhancementPresentation)

        var id: UUID {
            switch self {
            case .subtitles(let id): id
            case .gif(let request): request.id
            case .equalizer(let request): request.id
            case .enhancement(let request): request.id
            }
        }
    }

    private(set) var native: Panel?
    private(set) var subtitleID: UUID?

    func didPresentSubtitles(_ id: UUID, from controller: PlayerMoreFormController) {
        guard form === controller, case .subtitles(let current)? = native, current == id else { return }
        subtitleID = id
    }
    var isMenuPresented = false
    var handedOffToExternalPanel = false

    func reconcile(on button: PlayerMoreUIKitButton, current: Bool, admitted: (Panel) -> Bool,
                   show: (Panel) -> Void, dismiss: (UUID) -> Void, reset: () -> Void) {
        guard anchor === button else { return }
        // Presentation can fail synchronously and release the reservation.
        defer { button.isEnabled = current && !occupied }
        guard current else { reset(); return }
        guard let native else { return }
        guard admitted(native) else { dismiss(native.id); return }
        if !isMenuPresented && form == nil { show(native) }
    }

    func detach(_ button: PlayerMoreUIKitButton, reset: () -> Void) {
        guard anchor === button else { return }
        anchor = nil
        reset()
    }

    func reset(dismiss: (UUID) -> Void, release: () -> Void) {
        let shouldRelease = isMenuPresented && !handedOffToExternalPanel
        if isMenuPresented { isMenuPresented = false }
        if handedOffToExternalPanel { handedOffToExternalPanel = false }
        if let native {
            dismiss(native.id)
        } else if shouldRelease {
            release()
        }
    }
    var equalizer: PlayerEqualizerDrawerRequest? {
        guard case .equalizer(let request)? = native else { return nil }
        return request
    }
    @ObservationIgnored weak var anchor: PlayerMoreUIKitButton? {
        didSet {
            // The outgoing button's menu completion no longer owns this session.
            // On detach, reset still needs the old state to release its hold.
            guard let anchor, anchor !== oldValue else { return }
            if isMenuPresented != anchor.isMenuPresented {
                isMenuPresented = anchor.isMenuPresented
            }
        }
    }
    @ObservationIgnored weak var form: PlayerMoreFormController?

    var occupied: Bool { native != nil }

    func reserveEqualizer(_ request: PlayerEqualizerDrawerRequest) -> Bool {
        guard !occupied, request.access.feature == .equalizer, request.access.isValid,
              request.identity.owner == request.screenLease else { return false }
        native = .equalizer(request)
        return true
    }

    func reserveEnhancement(_ request: PlayerVideoEnhancementPresentation) -> Bool {
        let access = request.scope.access
        guard !occupied, access.feature == .videoEnhancement, access.isValid else { return false }
        native = .enhancement(request)
        return true
    }

    func finishNative(_ id: UUID, from controller: PlayerMoreFormController? = nil) -> Bool {
        guard native?.id == id, form === controller else { return false }
        form = nil
        if subtitleID != nil { subtitleID = nil }
        native = nil
        return true
    }

    func present(_ panel: Panel) -> Bool {
        guard !occupied else { return false }
        switch panel {
        case .equalizer(let request): return reserveEqualizer(request)
        case .enhancement(let request): return reserveEnhancement(request)
        case .subtitles, .gif:
            native = panel
            return true
        }
    }
}

@MainActor
struct PlayerMoreControl {
    let player: PlayerViewModel
    let screenLease: PlayerOwnerLease?
    let presentationReceipt: PlayerPresentationReceipt?
    let fullscreenHostIdentity: UUID?
    var showsAnimeOptions = false
    var portraitConfig: PlayerMorePortraitConfig? = nil
    var onOpenComments: (() -> Void)? = nil
    var omitsExpandedToolbarDuplicates = false
    var triggerStyle: PlayerMoreTriggerStyle = .playerChrome
    var onDownload: (() -> Void)?
    var onReport: (() -> Void)?
    var onHideVideo: (() -> Void)?
    var onBlockOwner: (() -> Void)?
    var onDanmakuSettings: (() -> Void)?
    var onSubtitleSettings: (() -> Void)?
    var onSponsorBlock: (() -> Void)?
    var onCast: (() -> Void)?
    var onOpenVideoEnhancementDrawer: ((PlayerVideoEnhancementPresentation) -> Void)? = nil
    var onOpenEqualizerDrawer: ((PlayerEqualizerDrawerRequest) -> Void)? = nil

    private let experiments = ExperimentalSettingsStore.shared
    private(set) var nativePanels: PlayerMorePanelController? = nil
    private var panels: PlayerMorePanelController {
        guard let nativePanels else { preconditionFailure("Menu actions require a bound panel controller") }
        return nativePanels
    }

    func bindNativeButton(_ button: PlayerMoreUIKitButton, panels: PlayerMorePanelController) {
        var menu = self
        menu.nativePanels = panels
        button.applyStyle(triggerStyle)
        menu.bindActions(to: button)
    }

    private func bindActions(to button: PlayerMoreUIKitButton) {
        panels.anchor = button
        button.buildMenuElements = { [weak button] in
            guard let button, panels.anchor === button else { return [] }
            let generation = player.loadGeneration
            let account = AccountManager.shared.identityRevision
            return PlayerMoreUIMenuBuilder.buildElements(
                player: player,
                policyContext: currentPolicyContext,
                actionAdmission: { [weak button] in
                    guard let button, panels.anchor === button else { return false }
                    return player.loadGeneration == generation && AccountManager.shared.identityRevision == account
                        && isCurrentMenu && !panels.occupied
                },
                actions: menuActions
            )
        }
        button.onMenuPresentationChanged = { [weak button] presented in
            guard let button, panels.anchor === button else { return }
            handleMenuPresentationChanged(presented)
        }
        button.cleanup = { [weak button] in
            guard let button else { return }
            panels.detach(button, reset: resetOwnedSubSheets)
        }
        button.observeSession { [weak button] in
            guard let button else { return }
            panels.reconcile(on: button, current: isCurrentMenu, admitted: canEditNative,
                             show: showNative, dismiss: dismissNative, reset: resetOwnedSubSheets)
        }
        button.refreshDeferredMenuIfIdle()
    }

    private var menuActions: PlayerMoreMenuActions {
        PlayerMoreMenuActions(
            onSwitchToStandardView: portraitConfig?.onSwitchToStandardView,
            onOpenDetails: portraitConfig?.onOpenDetails,
            onOpenComments: onOpenComments.map { callback in
                {
                    panels.handedOffToExternalPanel = true
                    callback()
                }
            },
            onCast: {
                if let onCast {
                    onCast()
                } else {
                    PlayerCastingController.shared.presentPicker()
                }
            },
            onDownload: onDownload,
            onCreateGIF: { openGIFCreator() },
            onOpenSubtitleSettings: { openSubtitleSettings() },
            onOpenVideoEnhancement: { openVideoEnhancement() },
            onSelectEqualizerPreset: { selectEqualizerPreset($0) },
            onOpenEqualizer: { openEqualizer() },
            onOpenDanmakuSettings: onDanmakuSettings.map { callback in
                {
                    panels.handedOffToExternalPanel = true
                    callback()
                }
            },
            onOpenSponsorBlock: onSponsorBlock.map { callback in
                {
                    panels.handedOffToExternalPanel = true
                    callback()
                }
            },
            onHideVideo: onHideVideo,
            onBlockOwner: onBlockOwner,
            onReport: onReport
        )
    }

    // MARK: - Policy & Session Validation

    private var currentPolicyContext: PlayerMoreSheetContext {
        let eqAllowed = experiments.isAllowed(.equalizer)
        let hasEqPresentation = eqAllowed
            && experiments.captureAccess(.equalizer) != nil
            && player.equalizerPresentationIdentity != nil
        let enhancementAllowed = experiments.isAllowed(.videoEnhancement)
        let enhancementEligible = player.isVideoEnhancementEligibleForStream
        return PlayerMoreSheetContext(
            mode: player.mode,
            isPortraitFullscreen: portraitConfig != nil,
            canOpenDetails: portraitConfig?.canOpenDetails ?? false,
            canOpenComments: onOpenComments != nil,
            canCreateGIF: VideoGIFSource.fromCurrentPlayer(player) != nil,
            hasAvailableQualities: !player.availableQualities.isEmpty,
            hasVideoChapters: !player.videoChapters.isEmpty,
            showsAnimeOptions: includesAnimeOptions,
            hasDanmakuSettings: onDanmakuSettings != nil,
            hasSponsorBlock: onSponsorBlock != nil,
            isVideoEnhancementAllowed: enhancementAllowed,
            isVideoEnhancementEligible: enhancementEligible,
            hasVideoEnhancementPresentation: currentEnhancementScope != nil,
            isEqualizerAllowed: eqAllowed,
            hasEqualizerPresentation: hasEqPresentation,
            hasDownload: onDownload != nil,
            hasHideVideo: onHideVideo != nil,
            hasBlockOwner: onBlockOwner != nil,
            hasReport: onReport != nil,
            omitsExpandedToolbarDuplicates: omitsExpandedToolbarDuplicates
        )
    }

    private var includesAnimeOptions: Bool {
        if showsAnimeOptions { return true }
        if let presentationReceipt, case .vod(_, _, .pgc) = presentationReceipt.context.source { return true }
        return false
    }

    private var isCurrentMenu: Bool {
        guard let screenLease, player.isCurrentOwner(screenLease) else { return false }
        guard let presentationReceipt else { return !player.isFullscreen }
        guard let fullscreenHostIdentity,
              presentationReceipt.context.ownerLease == screenLease else { return false }
        return player.isCurrentPresentationReceipt(presentationReceipt, hostIdentity: fullscreenHostIdentity)
    }

    private var isCurrentEqualizerPresentation: Bool {
        guard let equalizerPresentation = panels.equalizer else { return true }
        return isCurrentMenu && player.equalizerPresentationIdentity == equalizerPresentation.identity
            && experiments.isCurrentAccess(equalizerPresentation.access)
            && screenLease == equalizerPresentation.screenLease
            && presentationReceipt == equalizerPresentation.receipt
            && fullscreenHostIdentity == equalizerPresentation.hostIdentity
    }

    private var hasActiveOwnedSubSheet: Bool { panels.occupied }

    private var currentEnhancementScope: PlayerVideoEnhancementScope? {
        guard let screenLease,
              player.isCurrentOwner(screenLease),
              player.isVideoEnhancementEligibleForStream,
              let access = experiments.captureAccess(.videoEnhancement),
              player.isFullscreen == (presentationReceipt != nil) else {
            return nil
        }
        if let presentationReceipt {
            guard let fullscreenHostIdentity,
                  presentationReceipt.context.ownerLease == screenLease,
                  player.isCurrentPresentationReceipt(presentationReceipt, hostIdentity: fullscreenHostIdentity) else {
                return nil
            }
        }
        let backend = player.backend
        return PlayerVideoEnhancementScope(
            screenLease: screenLease,
            receipt: presentationReceipt,
            hostIdentity: fullscreenHostIdentity,
            surfaceLease: player.activeSurfaceLease,
            source: player.decoderRecoverySource(),
            loadGeneration: player.loadGeneration,
            backend: ObjectIdentifier(backend),
            backendGeneration: backend.runtimeGeneration,
            access: access
        )
    }

    // MARK: - Sub-Panel & Direct Actions

    private func present(_ panel: PlayerMorePanelController.Panel) {
        if panels.present(panel) { player.setDanmakuSettingsHold(true) }
    }

    private func openGIFCreator() {
        guard isCurrentMenu, let request = PlayerMoreGIFCreatorRequest.capture(from: player) else { return }
        present(.gif(request))
    }

    private func openSubtitleSettings() {
        guard isCurrentMenu else { return }
        if let onSubtitleSettings {
            panels.handedOffToExternalPanel = true
            onSubtitleSettings()
        } else {
            present(.subtitles(UUID()))
        }
    }

    private func openVideoEnhancement() {
        guard isCurrentMenu,
              let scope = currentEnhancementScope,
              experiments.isCurrentAccess(scope.access) else { return }
        let request = PlayerVideoEnhancementPresentation(scope: scope)
        if let onOpenVideoEnhancementDrawer {
            panels.handedOffToExternalPanel = true
            onOpenVideoEnhancementDrawer(request)
        } else if panels.reserveEnhancement(request) {
            player.setDanmakuSettingsHold(true)
        }
    }

    private func selectEqualizerPreset(_ presetID: String?) {
        guard isCurrentMenu,
              let identity = player.equalizerPresentationIdentity,
              let access = experiments.captureAccess(.equalizer),
              let screenLease,
              identity.owner == screenLease,
              experiments.isCurrentAccess(access) else { return }
        var config = player.equalizerConfiguration
        if let presetID {
            config = config.selectingPreset(presetID)
            config.enabled = true
        } else {
            config.enabled = false
        }
        player.updateEqualizer(config, presentation: identity, access: access)
    }

    private func openEqualizer() {
        guard isCurrentMenu,
              let identity = player.equalizerPresentationIdentity,
              let access = experiments.captureAccess(.equalizer),
              let screenLease,
              identity.owner == screenLease,
              experiments.isCurrentAccess(access) else { return }
        let request = PlayerEqualizerDrawerRequest(
            identity: identity,
            access: access,
            screenLease: screenLease,
            receipt: presentationReceipt,
            hostIdentity: fullscreenHostIdentity
        )
        if let onOpenEqualizerDrawer {
            panels.handedOffToExternalPanel = true
            onOpenEqualizerDrawer(request)
        } else if panels.reserveEqualizer(request) {
            player.setDanmakuSettingsHold(true)
        }
    }

    private func showNative(_ panel: PlayerMorePanelController.Panel) {
        guard panels.native?.id == panel.id, panels.form == nil else { return }
        guard canEditNative(panel), let anchor = panels.anchor, anchor.window != nil else {
            finishNative(panel.id)
            return
        }
        var responder: UIResponder? = anchor
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard let host = responder as? UIViewController, host.presentedViewController == nil,
              !host.isBeingDismissed else {
            finishNative(panel.id)
            return
        }
        let form = PlayerMoreFormController()
        panels.form = form
        form.show(from: host, player: player, panel: panel, admitted: {
            canEditNative(panel)
        }, subtitlesPresented: { id, controller in
            panels.didPresentSubtitles(id, from: controller)
        }, finished: { [weak form] in
            guard let form, panels.finishNative(panel.id, from: form) else { return }
            handleOwnedSubSheetDismiss()
        })
    }

    private func finishNative(_ id: UUID) {
        if panels.finishNative(id) { handleOwnedSubSheetDismiss() }
    }

    private func dismissNative(_ id: UUID) {
        guard panels.native?.id == id else { return }
        if let form = panels.form { form.requestClose() }
        else { finishNative(id) }
    }

    private func handleMenuPresentationChanged(_ presented: Bool) {
        panels.isMenuPresented = presented
        if presented {
            panels.handedOffToExternalPanel = false
            if isCurrentMenu {
                player.setDanmakuSettingsHold(true)
            }
        } else {
            let handedOff = panels.handedOffToExternalPanel
            panels.handedOffToExternalPanel = false
            if !handedOff,
               !PlayerMoreSheetPolicy.shouldHoldControls(
                   isMenuPresented: false,
                   hasActiveOwnedSubSheet: hasActiveOwnedSubSheet
               ) {
                releaseHoldIfOwned()
            }
        }
    }

    private func handleOwnedSubSheetDismiss() {
        if !PlayerMoreSheetPolicy.shouldHoldControls(
            isMenuPresented: panels.isMenuPresented,
            hasActiveOwnedSubSheet: hasActiveOwnedSubSheet
        ) {
            releaseHoldIfOwned()
        }
    }

    private func canEditNative(_ panel: PlayerMorePanelController.Panel) -> Bool {
        guard panels.native?.id == panel.id else { return false }
        switch panel {
        case .subtitles:
            return isCurrentMenu
        case .gif(let request):
            guard isCurrentMenu, let current = VideoGIFSource.fromCurrentPlayer(player) else { return false }
            // Metadata can arrive while the user is trimming a clip.
            switch (request.source, current) {
            case let (.vod(aid, cid, ep, _), .vod(nextAid, nextCid, nextEp, _)):
                return aid == nextAid && cid == nextCid && ep == nextEp
            case let (.offline(url, _), .offline(nextURL, _)):
                return url == nextURL
            default:
                return false
            }
        case .equalizer(let request):
            return panels.equalizer == request && isCurrentEqualizerPresentation
        case .enhancement(let request):
            return currentEnhancementScope == request.scope
                && experiments.isCurrentAccess(request.scope.access)
        }
    }

    private func resetOwnedSubSheets() {
        panels.reset(dismiss: dismissNative, release: releaseHoldIfOwned)
    }

    private func releaseHoldIfOwned() {
        if screenLease.map(player.isCurrentOwner) ?? false {
            player.setDanmakuSettingsHold(false)
        }
    }
}

// MARK: - UIKit Menu Trigger (Prevents SwiftUI Re-render Resets While Menu Scrolls)


@MainActor
final class PlayerMoreUIKitButton: UIButton {
    var buildMenuElements: (@MainActor () -> [UIMenuElement])?
    var onMenuPresentationChanged: (@MainActor (Bool) -> Void)?
    private(set) var isMenuPresented = false
    private var menuGeneration = 0
    private var currentStyle: PlayerMoreTriggerStyle
    fileprivate var cleanup: (() -> Void)?
    private var sessionUpdate: (() -> Void)?
    private var revision = 0

    func observeSession(_ update: @escaping () -> Void) {
        sessionUpdate = update
        scheduleUpdate()
    }

    private func scheduleUpdate() {
        revision &+= 1
        let token = revision
        Task { @MainActor [weak self] in
            guard let self, self.revision == token, let update = self.sessionUpdate else { return }
            withObservationTracking {
                update()
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self, self.revision == token else { return }
                    self.scheduleUpdate()
                }
            }
        }
    }

    func detachSession() {
        menuGeneration &+= 1
        isMenuPresented = false
        revision &+= 1
        sessionUpdate = nil
        buildMenuElements = nil
        onMenuPresentationChanged = nil
        cleanup?()
        cleanup = nil
    }

    private let platterContainer = UIView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let darkTintView = UIView()
    private let iconView = UIImageView()

    init(triggerStyle: PlayerMoreTriggerStyle) {
        self.currentStyle = triggerStyle
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        showsMenuAsPrimaryAction = true
        overrideUserInterfaceStyle = .dark
        accessibilityLabel = String(localized: "More")

        platterContainer.isUserInteractionEnabled = false
        platterContainer.clipsToBounds = true
        platterContainer.layer.borderWidth = 0.5
        platterContainer.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        addSubview(platterContainer)

        blurView.isUserInteractionEnabled = false
        platterContainer.addSubview(blurView)

        darkTintView.isUserInteractionEnabled = false
        darkTintView.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        platterContainer.addSubview(darkTintView)

        iconView.isUserInteractionEnabled = false
        iconView.tintColor = .white
        iconView.contentMode = .center
        platterContainer.addSubview(iconView)

        applyStyle(triggerStyle, force: true)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("PlayerMoreUIKitButton is created in code only")
    }

    func applyStyle(_ style: PlayerMoreTriggerStyle, force: Bool = false) {
        guard force || style != currentStyle else { return }
        currentStyle = style
        let fontSize: CGFloat = style == .portraitFeather ? 15 : 14
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: fontSize, weight: .semibold)
        iconView.image = UIImage(systemName: NavigationButtonStyle.more, withConfiguration: symbolConfig)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let diameter: CGFloat = currentStyle == .portraitFeather ? 36 : 34
        let platterFrame = CGRect(
            x: (bounds.width - diameter) * 0.5,
            y: (bounds.height - diameter) * 0.5,
            width: diameter,
            height: diameter
        )
        platterContainer.frame = platterFrame
        platterContainer.layer.cornerRadius = diameter * 0.5
        blurView.frame = platterContainer.bounds
        darkTintView.frame = platterContainer.bounds
        iconView.frame = platterContainer.bounds
    }

    func refreshDeferredMenuIfIdle() {
        guard !isMenuPresented else { return }
        menu = UIMenu(
            options: [],
            children: [
                UIDeferredMenuElement.uncached { [weak self] completion in
                    MainActor.assumeIsolated {
                        completion(self?.buildMenuElements?() ?? [])
                    }
                }
            ]
        )
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        menuGeneration &+= 1
        isMenuPresented = true
        onMenuPresentationChanged?(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let generation = menuGeneration
        let finish: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.menuGeneration == generation, self.isMenuPresented else { return }
                self.isMenuPresented = false
                self.onMenuPresentationChanged?(false)
                self.refreshDeferredMenuIfIdle()
            }
        }
        if let animator {
            animator.addCompletion(finish)
        } else {
            finish()
        }
    }
}
