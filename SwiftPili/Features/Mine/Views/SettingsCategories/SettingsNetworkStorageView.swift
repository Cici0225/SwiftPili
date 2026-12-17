import Foundation

extension SettingsCategoryController {
    func networkSections() -> [SettingsFormSection] {
        typealias Prefs = PlayerPlaybackPreferences
        let parallel = UserDefaults.standard.bool(forKey: MultiConnectionFeatureGate.defaultsKey)
        let update: (Bool) -> Void = { enabled in
            PlayerViewModel.shared.refreshMultiConnectionQuiet()
            if enabled { AppNoticeCenter.shared.show(String(localized: "Applies to the next video"), style: .success) }
        }
        let network = SettingsFormSection(String(localized: "Network & Delivery"), [
            .init(String(localized: "CDN Settings"), "server.rack",
                  value: SmartCDNSelector.isEnabled ? String(localized: "Smart CDN") : CDNService.current.label, .link(.cdn)),
            .menu(String(localized: "Preload Strategy"), "arrow.down.circle.dotted", values: Prefs.PreloadStrategy.allCases,
                  selected: Prefs.preloadStrategy, label: \.label) { Prefs.preloadStrategy = $0 },
            .preference(String(localized: "Parallel Connections"), "arrow.triangle.branch",
                        key: MultiConnectionFeatureGate.defaultsKey, changed: update),
            .preference(String(localized: "Use on Cellular"), "antenna.radiowaves.left.and.right",
                        key: MultiConnectionFeatureGate.cellularDefaultsKey, enabled: parallel, changed: update),
        ])
        let decoding = SettingsFormSection(String(localized: "Decoding & Engine"), [
            .init(String(localized: "Hardware Decoding"), "cpu", .toggle(Prefs.hardwareDecodeEnabled) { Prefs.hardwareDecodeEnabled = $0 }),
            .menu(String(localized: "Preferred Codec"), "film", values: VideoCodecPreference.allCases,
                  selected: Prefs.preferredCodec, label: \.label) { Prefs.preferredCodec = $0 },
            .init(String(localized: "Prewarm Decoder"), "bolt.badge.clock", .toggle(experiments.decoderPrewarmEnabled) { [experiments] in
                _ = experiments.setDecoderPrewarmEnabled($0)
            }),
        ])
        let limit = UserDefaults.standard.object(forKey: CacheManager.sizeLimitKey) as? Int ?? 500
        let storage = SettingsFormSection(String(localized: "Downloads & Storage"), [
            .preference(String(localized: "Multi-Connection Downloads"), "arrow.triangle.branch",
                        key: DownloadNetworkPolicy.multiConnectionSettingsKey, fallback: true),
            .preference(String(localized: "Download over Cellular"), "arrow.down.circle",
                        key: DownloadNetworkPolicy.cellularSettingsKey, fallback: true),
            .init(String(localized: "Cached Data"), "internaldrive", value: cacheSize, .text),
            .menu(String(localized: "Max Cache Size"), "gauge.with.needle", values: [100, 250, 500, 1024, 0],
                  selected: limit, label: Self.cacheLabel) {
                UserDefaults.standard.set($0, forKey: CacheManager.sizeLimitKey)
                CacheManager.apply()
            },
            .init(String(localized: "Clear Cache"), "trash", enabled: !clearingCache,
                  .destructive { [weak self] in self?.confirmCacheClear() }),
        ])
        return [network, decoding, storage]
    }

    static func cacheLabel(_ megabytes: Int) -> String {
        switch megabytes {
        case 0: String(localized: "Unlimited")
        case 1024: String(localized: "1 GB")
        default: "\(megabytes) MB"
        }
    }
}
