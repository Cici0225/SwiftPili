import UIKit

extension PlayerFormSection {
    /// Settings edit the defaults; the in-player surface only changes its active session.
    static func enhancement(player: PlayerViewModel?, capabilities: VideoEnhancementCapabilities = .current) -> [Self] {
        let defaults = ExperimentalSettingsStore.shared
        let engines = InterpolationBackendPreferencesStore.shared
        let mode = player?.videoSuperResolutionMode ?? defaults.videoEnhancementDefaultSRMode
        let target = player?.videoSuperResolutionTargetResolution ?? defaults.videoEnhancementDefaultTargetResolution
        let interpolation = player?.videoFrameInterpolationEnabled ?? defaults.videoEnhancementDefaultFrameInterpolation
        let engine = player?.videoFrameInterpolationBackend ?? engines.defaultBackend
        let vtSupported = capabilities.supportsVideoToolboxFrameInterpolation
        let canTune = player == nil || interpolation
        var sections: [Self] = []
        if let reason = player?.videoEnhancementControlStatus.bypassReason {
            sections.append(Self(rows: [
                .init(title: VideoEnhancementBypassDisplay.pausedMenuLabel(for: reason), symbol: "pause.circle",
                      control: .text(nil, .secondaryLabel))
            ]))
        } else if player == nil, let error = defaults.storageError {
            sections.append(Self(rows: [.init(title: error, control: .text(nil, .systemRed))]))
        }

        var resolution: [PlayerFormRow] = [
            .init(title: player == nil ? String(localized: "Default Super Resolution") : String(localized: "MetalFX Spatial"),
                  symbol: player == nil ? "sparkles.tv" : nil, control: .toggle(mode == .metalFXSpatial) { enabled in
                let next: VideoSuperResolutionMode = enabled ? .metalFXSpatial : .off
                if let player { player.setVideoSuperResolutionMode(next) }
                else { _ = defaults.setVideoEnhancementDefaultSRMode(next) }
            })
        ]
        if mode == .metalFXSpatial {
            resolution += targetRows(target) { next in
                if let player { player.setVideoSuperResolutionTargetResolution(next) }
                else { _ = defaults.setVideoEnhancementDefaultTargetResolution(next) }
            }
            resolution.append(.menu(String(localized: "Sharpness"), values: VideoSuperResolutionSharpness.allCases,
                                    selected: player?.videoSuperResolutionSharpness ?? defaults.videoEnhancementDefaultSharpness,
                                    label: \.label) { next in
                if let player { player.setVideoSuperResolutionSharpness(next) }
                else { _ = defaults.setVideoEnhancementDefaultSharpness(next) }
            })
            if let player {
                resolution.append(.init(title: String(localized: "Split-Screen Compare"),
                                        control: .toggle(player.videoSuperResolutionSplitCompare,
                                                         player.setVideoSuperResolutionSplitCompare)))
            }
        }
        resolution.append(.menu(String(localized: "Max Input Resolution"), values: VideoEnhancementMaxInputResolution.allCases,
                                selected: player?.videoEnhancementMaxInputResolution ?? defaults.videoEnhancementMaxInputResolution,
                                label: \.label) { next in
            if let player { player.setVideoEnhancementMaxInputResolution(next) }
            else { _ = defaults.setVideoEnhancementMaxInputResolution(next) }
        })
        if player == nil, mode != .metalFXSpatial || !target.isManual {
            resolution.append(.init(title: String(localized: "Limit to Screen Resolution"), symbol: "display",
                                    control: .toggle(defaults.videoEnhancementLimitToScreen) { next in
                _ = defaults.setVideoEnhancementLimitToScreen(next)
            }))
        }
        sections.append(Self(title: String(localized: "Super Resolution"), rows: resolution))

        let selected = engine.isSelectable(vtSupported: vtSupported) ? engine : engine.resolved(vtSupported: vtSupported)
        let frameRows: [PlayerFormRow] = [
            .init(title: player == nil ? String(localized: "Default Frame Interpolation") : String(localized: "Frame Interpolation"),
                  symbol: player == nil ? "film.stack" : nil, control: .toggle(interpolation) { next in
                if let player { player.setVideoFrameInterpolationEnabled(next) }
                else { _ = defaults.setVideoEnhancementDefaultFrameInterpolation(next) }
            }),
            .menu(String(localized: "Target Frame Rate"), values: VideoInterpolationRate.allCases,
                  selected: player?.videoInterpolationRate ?? defaults.videoEnhancementDefaultRate,
                  label: \.label, enabled: canTune) { next in
                if let player { player.setVideoInterpolationRate(next) }
                else { _ = defaults.setVideoEnhancementDefaultRate(next) }
            },
            .menu(String(localized: "Interpolation Engine"), values: VideoFrameInterpolationBackend.allCases,
                  selected: selected, label: \.label, enabled: canTune,
                  selectable: { $0.isSelectable(vtSupported: vtSupported) }) { next in
                guard next.isSelectable(vtSupported: vtSupported) else { return }
                if let player { player.setVideoFrameInterpolationBackend(next) }
                else { _ = engines.setDefaultBackend(next) }
            },
            .init(title: String(localized: "Force Frame Interpolation"), symbol: player == nil ? "bolt.fill" : nil,
                  enabled: canTune, control: .toggle(player?.videoForceFrameInterpolation ?? engines.defaultForceFrameInterpolation) { next in
                if let player { player.setVideoForceFrameInterpolation(next) }
                else { _ = engines.setDefaultForceFrameInterpolation(next) }
            })
        ]
        sections.append(Self(title: String(localized: "Frame Interpolation"),
                             footer: player == nil ? String(localized: "VideoEnhancementForceFIFooter") : nil,
                             rows: frameRows))
        if player == nil {
            sections.append(Self(title: String(localized: "Device Support"), rows: [
                .init(title: String(localized: "MetalFX Spatial"), symbol: capabilities.metalFXSpatial.symbolName,
                      control: .text(capabilities.metalFXSpatial.localizedText)),
                .init(title: String(localized: "Frame Interpolation"), symbol: capabilities.frameInterpolation.symbolName,
                      control: .text(capabilities.frameInterpolation.localizedText))
            ]))
        }
        return sections
    }

    static func targetRows(_ target: VideoSuperResolutionTargetResolution,
                           commit: @escaping (VideoSuperResolutionTargetResolution) -> Void) -> [PlayerFormRow] {
        typealias Target = VideoSuperResolutionTargetResolution
        var rows: [PlayerFormRow] = [
            .menu(String(localized: "Target Resolution"), values: Target.Preset.allCases,
                  selected: target.preset, label: \.label) { preset in
                switch preset {
                case .auto: commit(.auto)
                case .p1080: commit(.p1080)
                case .p1440: commit(.p1440)
                case .p2160: commit(.p2160)
                case .custom: commit(.customDefault(from: target))
                }
            }
        ]
        if let shortEdge = target.shortEdge {
            let range = Float(Target.minimumCustomShortEdge)...Float(Target.maximumCustomShortEdge)
            rows.append(.init(title: String(localized: "Target Output"), sliderTicks: [720, 1440, 2160], control: .adjustment(
                Float(shortEdge), range, Float(Target.customStep), stepper: true, { "\(Int($0))p" }
            ) { commit(.fromShortEdge(Int($0))) }))
        }
        return rows
    }
}
