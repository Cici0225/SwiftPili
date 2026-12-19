import SwiftUI
import UIKit
#if canImport(Translation)
import Translation
#endif

/// Single UIKit container for Apple's SwiftUI-only `.translationTask` modifier.
/// Lazily mounts the underlying `UIHostingController` only when subtitle translation
/// or the subtitle sheet/drawer is actually active so player entry never pays SwiftUI
/// hosting graph bootstrap on the transition frame.
@MainActor
final class SystemTranslationHostController: UIViewController {
    private var host: UIHostingController<SystemTranslationSurface>?
    private var hostHasContent = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
    }

    private func ensureHostMounted() -> UIHostingController<SystemTranslationSurface> {
        if let host { return host }
        loadViewIfNeeded()
        let created = UIHostingController(
            rootView: SystemTranslationSurface(configuration: nil, immersive: false, sceneID: nil, admits: nil)
        )
        created.safeAreaRegions = .container
        created.view.backgroundColor = .clear
        created.view.isUserInteractionEnabled = false
        created.view.accessibilityElementsHidden = true
        created.view.frame = .zero
        addChild(created)
        view.addSubview(created.view)
        created.didMove(toParent: self)
        host = created
        return created
    }

    func update(
        configuration: PlayerViewportController.Configuration?,
        immersive: Bool = false,
        sceneID: UUID? = nil,
        admits: (@MainActor () -> Bool)? = nil
    ) {
        guard let configuration, Self.needsTranslationHost(configuration: configuration, admits: admits) else {
            clear()
            return
        }
        let mounted = ensureHostMounted()
        mounted.rootView = SystemTranslationSurface(
            configuration: configuration,
            immersive: immersive,
            sceneID: sceneID,
            admits: admits
        )
        hostHasContent = true
    }

    func clear() {
        guard hostHasContent, let host else { return }
        host.rootView = SystemTranslationSurface(configuration: nil, immersive: false, sceneID: nil, admits: nil)
        hostHasContent = false
    }

    private static func needsTranslationHost(
        configuration: PlayerViewportController.Configuration,
        admits: (@MainActor () -> Bool)?
    ) -> Bool {
        guard admits?() ?? true else { return false }
        if configuration.panels.subtitleID != nil { return true }
        if let drawer = configuration.overlays.drawer, case .subtitles = drawer.page { return true }
        if configuration.interaction.presentations?.request?.sheet == .subtitles { return true }
        let player = configuration.input.player
        return configuration.input.active
            && !configuration.input.casting
            && (player.hasAnyActiveSubtitle || player.isAutoTranslationEnabled)
    }
}

private struct SystemTranslationSurface: View {
    let configuration: PlayerViewportController.Configuration?
    let immersive: Bool
    let sceneID: UUID?
    let admits: (@MainActor () -> Bool)?

    @ViewBuilder var body: some View {
        if let configuration {
            let player = configuration.input.player
            let allowed = admits?() ?? true
            if allowed {
                if let id = configuration.panels.subtitleID {
                    SubtitleTranslationTask(player: player, sceneID: sceneID, priority: 2).id(id)
                } else if let drawer = configuration.overlays.drawer, case .subtitles = drawer.page {
                    SubtitleTranslationTask(player: player, sceneID: sceneID, priority: 2).id(drawer.id)
                } else if configuration.interaction.presentations?.request?.sheet == .subtitles {
                    SubtitleTranslationTask(player: player, sceneID: sceneID, priority: 2)
                }
                if configuration.input.active, !configuration.input.casting,
                   player.hasAnyActiveSubtitle || player.isAutoTranslationEnabled {
                    SubtitleTranslationTask(player: player, sceneID: sceneID, priority: immersive ? 1 : 0)
                }
            }
        }
    }
}

/// Inline, fullscreen and settings use priorities 0, 1 and 2 respectively.
private struct SubtitleTranslationTask: View {
    @State private var host = SubtitleTranslationHost()
    let player: PlayerViewModel
    let sceneID: UUID?
    let priority: Int

    var body: some View {
        PlayerSubtitleViewport(player: player, translation: host, presentation: .init(),
                               translationOnlyPriority: priority, sceneID: sceneID)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            #if canImport(Translation)
            .translationTask(
                host.configuration,
                action: Self.makeTranslationAction(
                    service: host.service, hostID: host.id, expectedKey: host.activeKey,
                    admitted: { [player, sceneID, priority] in
                        SubtitleTranslationHost.admits(player, sceneID: sceneID, priority: priority)
                    }
                )
            )
            #endif
    }

    #if canImport(Translation)
    private nonisolated static func makeTranslationAction(
        service: SystemSubtitleTranslationService?,
        hostID: UUID,
        expectedKey: SubtitleTranslationSessionKey?,
        admitted: @escaping @MainActor @Sendable () -> Bool
    ) -> (TranslationSession) async -> Void {
        { session in
            guard let service, let key = expectedKey, !Task.isCancelled,
                  await service.activeSessionKey(for: hostID) == key, await admitted() else { return }
            await SystemSubtitleTranslationService.runTranslationSession(
                session,
                service: service,
                sessionKey: key
            )
        }
    }
    #endif
}

private struct PlayerSubtitleViewport: UIViewRepresentable {
    let player: PlayerViewModel
    var translation: SubtitleTranslationHost? = nil
    let presentation: PlayerSubtitleOverlayView.Presentation
    var translationOnlyPriority: Int? = nil
    var sceneID: UUID? = nil

    func makeUIView(context: Context) -> PlayerSubtitleOverlayView { PlayerSubtitleOverlayView() }

    func updateUIView(_ view: PlayerSubtitleOverlayView, context: Context) {
        view.bind(player: player, presentation: presentation, reduceMotion: context.environment.accessibilityReduceMotion,
                  translation: translation, translationOnlyPriority: translationOnlyPriority, sceneID: sceneID)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerSubtitleOverlayView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleUIView(_ view: PlayerSubtitleOverlayView, coordinator: ()) { view.unbind() }
}
