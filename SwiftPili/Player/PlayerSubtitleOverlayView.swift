import Observation
import UIKit
#if canImport(Translation)
import Translation
#endif

@MainActor @Observable
final class SubtitleTranslationHost {
    static func admits(_ player: PlayerViewModel, sceneID: UUID?, priority: Int) -> Bool {
        if let active = player.routeOwnership.activeSceneID {
            if let sceneID { return active == sceneID }
            // Standalone inline mounts must identify their scene once ownership is bound.
            return priority > 0
        }
        return true
    }

    private(set) var id = UUID()
    private(set) var service: SystemSubtitleTranslationService?
    private(set) var activeKey: SubtitleTranslationSessionKey?
    #if canImport(Translation)
    private(set) var configuration: TranslationSession.Configuration?
    #endif
    @ObservationIgnored private var priority: Int?

    func bind(service: SystemSubtitleTranslationService, priority: Int) {
        guard self.service !== service || self.priority != priority else { return }
        let changedService = self.service !== service
        if changedService {
            unbind()
            self.service = service
        }
        self.priority = priority
        service.registerHost(id, priority: priority)
        if changedService { observe(id) }
    }

    func unbind() {
        guard let service else { return }
        service.unregisterHost(id)
        id = UUID()
        self.service = nil
        priority = nil
        activeKey = nil
        #if canImport(Translation)
        configuration = nil
        #endif
    }

    private func observe(_ registration: UUID) {
        guard id == registration, let service else { return }
        let key = withObservationTracking {
            service.activeSessionKey(for: registration)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe(registration) }
        }
        guard key != activeKey else { return }
        #if canImport(Translation)
        syncConfiguration(for: key)
        #else
        activeKey = key
        #endif
    }

    #if canImport(Translation)
    private func syncConfiguration(for newKey: SubtitleTranslationSessionKey?) {
        guard let newKey else {
            activeKey = nil
            configuration = nil
            return
        }
        let previousKey = activeKey
        activeKey = newKey
        let sourceLanguage = newKey.sourceIdentifier.map { Locale.Language(identifier: $0) }
        let targetLanguage = Locale.Language(identifier: newKey.targetIdentifier)
        if var existing = configuration,
           previousKey?.sourceIdentifier == newKey.sourceIdentifier,
           previousKey?.targetIdentifier == newKey.targetIdentifier {
            if previousKey?.revision != newKey.revision {
                existing.invalidate()
                configuration = existing
            }
        } else {
            configuration = TranslationSession.Configuration(
                source: sourceLanguage,
                target: targetLanguage
            )
        }
    }
    #endif
}

struct PlayerSubtitleLayoutPadding: Equatable, Sendable {
    static let portraitAvoidanceBaseBottom: CGFloat = 158
    static let storyMetadataAvoidanceBaseBottom: CGFloat = 232

    let avoidsPortraitAlwaysOnChrome: Bool
    let leading: CGFloat
    let trailing: CGFloat
    let bottom: CGFloat

    static func resolve(
        isFullscreenHost: Bool,
        isPlayerFullscreen: Bool,
        isPortraitContent: Bool,
        mode: PlayerMode,
        portraitPureViewEnabled: Bool,
        portraitChromeBottomInset: CGFloat,
        styleBottomOffset: Double
    ) -> Self {
        let avoids = isFullscreenHost
            && isPortraitContent
            && mode != .live
            && !portraitPureViewEnabled
        let portraitExtraSafeArea = max(0, portraitChromeBottomInset - PlayerChromeInsets.fullscreenBottomFloor)
        let bottom = (
            avoids
                ? (Self.portraitAvoidanceBaseBottom + portraitExtraSafeArea)
                : (isPlayerFullscreen ? 52 : 28)
        ) + CGFloat(styleBottomOffset)
        return Self(
            avoidsPortraitAlwaysOnChrome: avoids,
            leading: avoids ? 20 : 24,
            trailing: avoids ? 64 : 24,
            bottom: bottom
        )
    }

    static func resolve(
        isFullscreenHost: Bool,
        isPlayerFullscreen: Bool,
        isPortraitContent: Bool,
        isPortraitImmersive: Bool,
        mode: PlayerMode,
        portraitPureViewEnabled: Bool,
        portraitChromeBottomInset: CGFloat,
        controlsVisible: Bool,
        bottomSafeArea: CGFloat,
        styleBottomOffset: Double
    ) -> Self {
        let avoids = isFullscreenHost
            && isPortraitImmersive
            && mode != .live
            && !portraitPureViewEnabled
        let baseBottom: CGFloat
        if avoids {
            let portraitExtraSafeArea = max(0, portraitChromeBottomInset - PlayerChromeInsets.fullscreenBottomFloor)
            baseBottom = Self.storyMetadataAvoidanceBaseBottom + portraitExtraSafeArea
        } else if isPortraitImmersive && portraitPureViewEnabled {
            let effectiveBottomSafe = max(bottomSafeArea, portraitChromeBottomInset)
            baseBottom = max(52, effectiveBottomSafe + 36)
        } else if isPlayerFullscreen {
            baseBottom = controlsVisible
                ? ((mode.isSeekable ? 102 : 96) + bottomSafeArea)
                : max(28, bottomSafeArea + 18)
        } else {
            baseBottom = controlsVisible
                ? ((mode.isSeekable ? 88 : 74) + bottomSafeArea)
                : (28 + bottomSafeArea)
        }
        return Self(
            avoidsPortraitAlwaysOnChrome: avoids,
            leading: avoids ? 20 : 24,
            trailing: avoids ? 64 : 24,
            bottom: max(0, baseBottom + CGFloat(styleBottomOffset))
        )
    }
}

@MainActor
final class PlayerSubtitleOverlayView: UIView {
    struct Presentation: Equatable {
        var fullscreenSurface: Bool?
        var portraitInset: CGFloat = 0
        var portraitImmersive: Bool?
        var controlsVisible: Bool?
        var bottomSafeArea: CGFloat?
    }

    struct Caption: Equatable {
        let primary: String?
        let secondary: String?
        let fullscreen: Bool
        let scale: SubtitleFontSizeScale
        let background: SubtitleBackgroundStyle
        let opacity: Double
    }

    let caption = SubtitleCaptionView()
    private var player: PlayerViewModel?
    private var style: SubtitleStylePreferences?
    private var translation: SubtitleTranslationHost?
    private var translationOnlyPriority: Int?
    private var sceneID: UUID?
    private var loadGeneration: Int?
    private var presentation = Presentation()
    private var reduceMotion = false
    private var observationID: UInt64 = 0
    private(set) var initialTask: Task<Void, Never>?
    private var content: Caption?
    private var padding: PlayerSubtitleLayoutPadding?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        caption.isHidden = true
        addSubview(caption)
        registerForTraitChanges([UITraitLayoutDirection.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func bind(player: PlayerViewModel, presentation: Presentation, reduceMotion: Bool,
              style: SubtitleStylePreferences = .shared, translation: SubtitleTranslationHost? = nil,
              translationOnlyPriority: Int? = nil, sceneID: UUID? = nil) {
        guard self.player !== player || self.style !== style || self.presentation != presentation
                || self.reduceMotion != reduceMotion || self.translation !== translation
                || self.translationOnlyPriority != translationOnlyPriority || self.sceneID != sceneID else { return }
        if self.player !== player || self.translation !== translation || self.sceneID != sceneID {
            self.translation?.unbind()
        }
        self.sceneID = sceneID
        if self.player !== player || self.style !== style || translationOnlyPriority != nil { clear() }
        self.translationOnlyPriority = translationOnlyPriority
        self.translation = translation
        self.player = player
        self.style = style
        self.presentation = presentation
        self.reduceMotion = reduceMotion
        restartObservation()
    }

    func unbind() {
        translation?.unbind()
        translation = nil
        translationOnlyPriority = nil
        sceneID = nil
        player = nil
        style = nil
        restartObservation()
        clear()
    }

    private func clear() {
        loadGeneration = nil
        caption.layer.removeAllAnimations()
        caption.isHidden = true
        content = nil
        padding = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            translation?.unbind()
            clear()
        }
        restartObservation()
    }

    private func restartObservation() {
        observationID &+= 1
        initialTask?.cancel()
        initialTask = nil
        guard window != nil, player != nil else { return }
        // Start outside updateUIView so cue changes never invalidate the SwiftUI host.
        initialTask = Task { @MainActor [weak self, observationID] in self?.refresh(observationID) }
    }

    private func refresh(_ id: UInt64) {
        guard id == observationID, window != nil, let player, let style else { return }
        if let translationOnlyPriority {
            let service = withObservationTracking { () -> SystemSubtitleTranslationService? in
                guard SubtitleTranslationHost.admits(player, sceneID: sceneID, priority: translationOnlyPriority)
                else { return nil }
                return player.session.subtitleTranslationService
            } onChange: { [weak self] in
                Task { @MainActor in self?.refresh(id) }
            }
            if let service {
                translation?.bind(service: service, priority: translationOnlyPriority)
            } else {
                translation?.unbind()
            }
            return
        }
        let (next, insets, service, priority, generation) = withObservationTracking {
            let host = presentation.fullscreenSurface ?? player.isFullscreen
            let fullscreen = player.isFullscreen || host
            let portrait = player.isPortraitContent || presentation.portraitInset > 0
            let immersive = presentation.portraitImmersive ?? (host && portrait && player.mode != .live)
            let insets = PlayerSubtitleLayoutPadding.resolve(
                isFullscreenHost: host, isPlayerFullscreen: fullscreen,
                isPortraitContent: portrait, isPortraitImmersive: immersive,
                mode: player.mode, portraitPureViewEnabled: player.portraitPureViewEnabled,
                portraitChromeBottomInset: presentation.portraitInset,
                controlsVisible: presentation.controlsVisible ?? (!immersive && player.showControls),
                bottomSafeArea: presentation.bottomSafeArea ?? presentation.portraitInset,
                styleBottomOffset: style.bottomOffset
            )
            let caption = Caption(primary: player.subtitleText, secondary: player.secondarySubtitleText,
                                  fullscreen: fullscreen, scale: style.fontSizeScale,
                                  background: style.backgroundStyle, opacity: style.backgroundOpacity)
            let enabled = translation != nil &&
                SubtitleTranslationHost.admits(player, sceneID: sceneID, priority: host ? 1 : 0) &&
                (player.hasAnyActiveSubtitle || player.isAutoTranslationEnabled)
            return (caption, insets, enabled ? player.session.subtitleTranslationService : nil,
                    host ? 1 : 0, player.loadGeneration)
        } onChange: { [weak self] in
            Task { @MainActor in self?.refresh(id) }
        }
        // Never animate a new source from the previous video's caption position.
        if loadGeneration != generation {
            clear()
            loadGeneration = generation
        }
        if let service {
            translation?.bind(service: service, priority: priority)
        } else {
            translation?.unbind()
        }
        render(next, padding: insets)
    }

    func render(_ next: Caption, padding insets: PlayerSubtitleLayoutPadding) {
        guard content != next || padding != insets else { return }
        let move = padding != nil && padding != insets && !caption.isHidden && !reduceMotion && window != nil
        if content != next {
            content = next
            caption.configure(primary: next.primary, secondary: next.secondary, fullscreen: next.fullscreen,
                              scale: next.scale, background: next.background, opacity: next.opacity)
            if caption.isHidden { caption.layer.removeAllAnimations() }
        }
        padding = insets
        setNeedsLayout()
        if move && !caption.isHidden {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
                self.layoutIfNeeded()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let padding, !caption.isHidden else { return }
        let width = max(0, bounds.width - padding.leading - padding.trailing)
        let size = caption.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let left = effectiveUserInterfaceLayoutDirection == .rightToLeft ? padding.trailing : padding.leading
        caption.frame = CGRect(x: bounds.minX + left + (width - size.width) / 2,
                               y: bounds.maxY - padding.bottom - size.height, width: size.width, height: size.height)
    }
}
