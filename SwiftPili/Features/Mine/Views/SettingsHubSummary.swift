import Foundation

@MainActor
struct SettingsHubSummary {
    var cacheSize = "…"

    var appearanceMode: AppearanceMode {
        let raw = UserDefaults.standard.string(forKey: AppearanceMode.storageKey) ?? ""
        return AppearanceMode(rawValue: raw) ?? .system
    }

    static func appearanceLabel(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: String(localized: "Follow System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }

    private var experiments: ExperimentalSettingsStore { .shared }

    var defaultQualitySummary: String {
        Self.qualitySummary(wifi: PlayerPlaybackPreferences.wifiQuality,
                            cellular: PlayerPlaybackPreferences.cellularQuality)
    }

    static func qualitySummary(wifi: Int, cellular: Int) -> String {
        SettingsSummaryFormatter.join([
            "Wi-Fi \(qualityLabel(for: wifi))",
            "\(String(localized: "Cellular")) \(qualityLabel(for: cellular))",
        ])
    }

    private static func qualityLabel(for qualityID: Int) -> String {
        PlayerViewModel.qualityMap[qualityID] ?? "\(qualityID)"
    }

    func categorySummary(for category: SettingsCategory) -> String {
        switch category {
        case .appearanceLayout: appearanceSummary
        case .playbackBehavior: playbackSummary
        case .overlaysHub: overlaysSummary
        case .avHaptics: avHapticsSummary
        case .communityPrivacy: communitySummary
        case .networkStorage: networkStorageSummary
        case .diagnosticsAbout: diagnosticsAboutSummary
        }
    }

    private var appearanceSummary: String {
        let defaults = UserDefaults.standard
        let homeLayoutRaw = defaults.string(forKey: HomeLayoutMode.storageKey) ?? ""
        let shareCardStyleRaw = defaults.string(forKey: "share_card_style") ?? ""
        let modeText = Self.appearanceLabel(appearanceMode)
        let accentText: String = if let theme = AccentStore.shared.theme {
            String(localized: String.LocalizationValue(theme.rawValue))
        } else {
            String(localized: "System (accent)")
        }
        let layoutText: String = switch HomeLayoutMode(rawValue: homeLayoutRaw) ?? .grid {
        case .grid: String(localized: "Grid")
        case .list: String(localized: "List")
        }
        let shareStyleText: String = switch ShareCardStyle(rawValue: shareCardStyleRaw) ?? .ambientDark {
        case .editorialLight: String(localized: "Light Card")
        case .ambientDark: String(localized: "Dark Glow")
        }
        return SettingsSummaryFormatter.join([modeText, accentText, layoutText, shareStyleText])
    }

    private var playbackSummary: String {
        let playbackOrder = PlayerViewModel.existingShared?.playbackOrder ?? PlayerPlaybackPreferences.playbackOrder
        return SettingsSummaryFormatter.join([
            "Wi-Fi \(Self.qualityLabel(for: PlayerPlaybackPreferences.wifiQuality))",
            playbackOrder.label,
            PlayerPlaybackPreferences.loadingDisplayMode.label,
        ])
    }

    private var overlaysSummary: String {
        let onText = String(localized: "On")
        let offText = String(localized: "Off")
        let subtitleStatus = SubtitleStylePreferences.shared.hasAutoSubtitleBehaviorEnabled
            ? String(localized: "Auto") : String(localized: "Manual")
        return SettingsSummaryFormatter.join([
            "\(String(localized: "Danmaku")) \(DanmakuFeatureGate.isEnabled() ? onText : offText)",
            "\(String(localized: "Subtitles")) \(subtitleStatus)",
            "\(String(localized: "SponsorBlock")) \(SponsorBlockManager.shared.isEnabled ? onText : offText)",
        ])
    }

    private var avHapticsSummary: String {
        var parts: [String] = []
        if experiments.isAllowed(.equalizer) {
            let config = PlayerViewModel.existingShared?.equalizerConfiguration
                ?? PlayerEqualizerPreferences.equalizerConfiguration
            let eq = PlayerEqualizerDisplay.summary(for: config)
            parts.append("\(String(localized: "Equalizer")) \(eq)")
        }
        if experiments.isAllowed(.videoEnhancement) {
            parts.append("\(String(localized: "Video Enhancement")) \(videoEnhancementSummary)")
        }
        let haptics = PlayerHapticsManager.shared
        let active = haptics.interactionHapticsEnabled || haptics.dynamicVideoHapticsEnabled
        let status = active ? String(localized: "On") : String(localized: "Off")
        parts.append("\(String(localized: "Haptic Feedback")) \(status)")
        return SettingsSummaryFormatter.join(parts)
    }

    private var communitySummary: String {
        let filterStore = LocalContentFilterStore.shared
        let localFilterValue: String
        if !filterStore.isEnabled {
            localFilterValue = String(localized: "Off")
        } else if filterStore.activeRuleCount > 0 {
            localFilterValue = "\(filterStore.activeRuleCount)"
        } else {
            localFilterValue = String(localized: "On")
        }
        return SettingsSummaryFormatter.join([
            "\(String(localized: "Local Content Filter")) \(localFilterValue)",
            "\(String(localized: "AI Comment Filter")) \(aiCommentFilterSummary)",
            "\(String(localized: "Blocked Users")) \(BlocklistManager.shared.blockedMids.count)",
        ])
    }

    private var networkStorageSummary: String {
        SettingsSummaryFormatter.join([
            SmartCDNSelector.isEnabled ? String(localized: "Smart CDN") : CDNService.current.label,
            PlayerPlaybackPreferences.preferredCodec.shortLabel,
            cacheSize,
        ])
    }

    private var diagnosticsAboutSummary: String {
        var parts: [String] = []
        if UserDefaults.standard.bool(forKey: "debug_logging_enabled") {
            parts.append("\(String(localized: "Debug Logging")) \(String(localized: "On"))")
        }
        if experiments.snapshot.masterEnabled {
            parts.append("\(String(localized: "Experimental Features")) \(String(localized: "On"))")
        }
        if let version = AppBuildInfo.current.version {
            parts.append("v\(version)")
        }
        return SettingsSummaryFormatter.join(parts)
    }

    var videoEnhancementSummary: String {
        let srMode = experiments.videoEnhancementDefaultSRMode
        switch (srMode, experiments.videoEnhancementDefaultFrameInterpolation) {
        case (.off, false): return String(localized: "Off")
        case (.off, true): return String(localized: "FRC")
        case (_, false): return srMode.shortLabel
        case (_, true): return "\(srMode.shortLabel) + \(String(localized: "FRC"))"
        }
    }

    var aiCommentFilterSummary: String {
        guard experiments.isAllowed(.aiCommentFilter) else { return String(localized: "Off") }
        let config = experiments.commentAIFilter
        if config.rules.customThresholdOverride != nil {
            return "\(config.mode.localizedTitle) \(config.effectiveThreshold)%"
        }
        return config.sensitivity.localizedTitle
    }
}
