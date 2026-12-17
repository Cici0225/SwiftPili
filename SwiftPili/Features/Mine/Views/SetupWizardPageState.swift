import UIKit

enum SetupWizardPolicy {
    static let completedStorageKey = "setup_wizard_completed_v1"
}

enum SetupWizardStep: Int, CaseIterable {
    case appearance, playback, networkAndCommunity, ready

    var title: String {
        switch self {
        case .appearance: String(localized: "Appearance & Layout")
        case .playback: String(localized: "Playback & Experience")
        case .networkAndCommunity: String(localized: "Network & Community")
        case .ready: String(localized: "Get Started")
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: String(localized: "Choose your theme, accent color, ambient glow, and feed layout.")
        case .playback: String(localized: "Configure streaming quality, danmaku, background playback, and SponsorBlock.")
        case .networkAndCommunity: String(localized: "Optimize CDN routing, comment filtering, and clipboard link detection.")
        case .ready: String(localized: "Sign in to sync your Bilibili account or start browsing right away.")
        }
    }

    var icon: String {
        switch self {
        case .appearance: "paintpalette.fill"
        case .playback: "play.tv.fill"
        case .networkAndCommunity: "network"
        case .ready: "sparkles"
        }
    }
}

struct SetupWizardPageState {
    private(set) var step: SetupWizardStep = .appearance
    private(set) var isFinished = false

    mutating func back() {
        guard !isFinished, let previous = SetupWizardStep(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    mutating func advance() {
        guard !isFinished else { return }
        if let next = SetupWizardStep(rawValue: step.rawValue + 1) {
            step = next
        } else {
            finish()
        }
    }

    mutating func finish() {
        isFinished = true
    }
}

// Every edit goes straight to the owning preference. Reopening or skipping never commits a draft.
@MainActor
protocol SetupWizardSettings: AnyObject {
    var appearance: AppearanceMode { get set }
    var theme: AccentTheme { get set }
    var supportsAlternateIcons: Bool { get }
    var syncAppIcon: Bool { get set }
    var ambient: Bool { get set }
    var layout: HomeLayoutMode { get set }
    var aspect: CoverAspect { get set }
    var display: CoverDisplayMode { get set }
    var supportsPadDetailSplit: Bool { get }
    var detailStartsInStage: Bool { get set }
    var wifiQuality: Int { get set }
    var danmaku: Bool { get set }
    var backgroundAudio: Bool { get set }
    var pictureInPicture: Bool { get set }
    var miniPlayer: Bool { get set }
    var sponsorBlock: Bool { get set }
    var resume: Bool { get set }
    var smartCDN: Bool { get set }
    var blockPCDN: Bool { get set }
    var canEditFilter: Bool { get }
    var commentFilter: Bool { get set }
    var clipboard: Bool { get set }
    var isLoggedIn: Bool { get }
    func complete()
}

@MainActor
final class SetupWizardPreferences: SetupWizardSettings {
    private let defaults: UserDefaults
    private var experiments: ExperimentalSettingsStore { .shared }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var appearance: AppearanceMode {
        get { AppearanceMode(rawValue: defaults.string(forKey: AppearanceMode.storageKey) ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: AppearanceMode.storageKey) }
    }

    var theme: AccentTheme {
        get { AccentTheme.current ?? .bilibiliPink }
        set {
            AccentTheme.current = newValue
            AccentStore.shared.reload()
            AppIconSync.syncIfEnabled(for: newValue)
        }
    }

    var supportsAlternateIcons: Bool { UIApplication.shared.supportsAlternateIcons }
    var syncAppIcon: Bool {
        get { AppIconSync.isEnabled }
        set {
            AppIconSync.isEnabled = newValue
            if newValue { AppIconSync.syncIfEnabled(for: theme) }
        }
    }

    var ambient: Bool {
        get { experiments.ambientModeEnabled }
        set { experiments.setAmbientModeEnabled(newValue) }
    }

    var layout: HomeLayoutMode {
        get { HomeLayoutMode(rawValue: defaults.string(forKey: HomeLayoutMode.storageKey) ?? "") ?? .grid }
        set { defaults.set(newValue.rawValue, forKey: HomeLayoutMode.storageKey) }
    }

    var aspect: CoverAspect {
        get { CoverAspect.current }
        set {
            CoverAspect.current = newValue
            CoverPresentationStore.shared.reload()
        }
    }

    var display: CoverDisplayMode {
        get { CoverDisplayMode.current }
        set {
            CoverDisplayMode.current = newValue
            CoverPresentationStore.shared.reload()
        }
    }

    var supportsPadDetailSplit: Bool { DeviceCapability.supportsPadDetailSplit }
    var detailStartsInStage: Bool {
        get { defaults.bool(forKey: DetailStagePreferences.startsInStageKey) }
        set { defaults.set(newValue, forKey: DetailStagePreferences.startsInStageKey) }
    }

    var wifiQuality: Int {
        get { PlayerPlaybackPreferences.wifiQuality }
        set { PlayerPlaybackPreferences.wifiQuality = newValue }
    }

    var danmaku: Bool {
        get { DanmakuFeatureGate.isEnabled(defaults) }
        set { defaults.set(newValue, forKey: DanmakuFeatureGate.defaultsKey) }
    }

    var backgroundAudio: Bool {
        get { PlayerPlaybackPreferences.backgroundAudioEnabled }
        set {
            PlayerPlaybackPreferences.backgroundAudioEnabled = newValue
            PlayerViewModel.shared.applyPlaybackContinuationSettings()
        }
    }

    var pictureInPicture: Bool {
        get { PlayerPlaybackPreferences.pictureInPictureEnabled }
        set {
            guard backgroundAudio else { return }
            PlayerPlaybackPreferences.pictureInPictureEnabled = newValue
            PlayerViewModel.shared.applyPlaybackContinuationSettings()
        }
    }

    var miniPlayer: Bool {
        get { PlayerPlaybackPreferences.inAppMiniPlayerEnabled }
        set {
            PlayerPlaybackPreferences.inAppMiniPlayerEnabled = newValue
            if !newValue { PlayerViewModel.shared.dismissMiniPlayer() }
        }
    }

    var sponsorBlock: Bool {
        get { SponsorBlockManager.shared.isEnabled }
        set { SponsorBlockManager.shared.isEnabled = newValue }
    }

    var resume: Bool {
        get { PlayerPlaybackPreferences.resumePlayback }
        set { PlayerPlaybackPreferences.resumePlayback = newValue }
    }

    var smartCDN: Bool {
        get { SmartCDNSelector.isEnabled }
        set {
            SmartCDNSelector.isEnabled = newValue
            if newValue {
                Task { await SmartCDNSelector.shared.warmUp(trigger: "setup wizard", force: true) }
            } else {
                SmartCDNSelector.shared.invalidateCache(reason: "setup wizard")
            }
        }
    }

    var blockPCDN: Bool {
        get { CDNHostPolicy.blockPCDN }
        set { CDNHostPolicy.blockPCDN = newValue }
    }

    var canEditFilter: Bool { experiments.storageError == nil }
    var commentFilter: Bool {
        get { experiments.isAllowed(.aiCommentFilter) }
        set {
            guard canEditFilter else { return }
            experiments.setGranted(newValue, for: .aiCommentFilter)
        }
    }

    var clipboard: Bool {
        get { defaults.bool(forKey: ClipboardLinkDetector.settingsKey) }
        set { defaults.set(newValue, forKey: ClipboardLinkDetector.settingsKey) }
    }

    var isLoggedIn: Bool { AuthManager.shared.isLoggedIn }

    func complete() {
        defaults.set(true, forKey: SetupWizardPolicy.completedStorageKey)
    }
}
