import UIKit

extension LiveRoomStageState {
    func inlineQuality(roomID: Int, position: PlayerRoutePosition?, room: LiveRoomViewModel,
                       player: PlayerViewModel, coordinator: AppCoordinator, immersive: Bool) -> LiveQualityControl? {
        guard !immersive, !player.isFullscreenPresentationActive, player.mode == .live,
              let lease = room.playerOwnerLease, player.isCurrentOwner(lease),
              room.streamUnavailable == nil, !room.availableQualities.isEmpty,
              coordinator.isActivePlayerRoute(.live(roomID), position: position) else { return nil }

        let admitted: @MainActor (Int) -> Bool = { [weak self, weak room] quality in
            guard let self, let room, self.acceptsQualityChange,
                  room.playerOwnerLease == lease, player.isCurrentOwner(lease),
                  player.mode == .live, !player.isFullscreen, !player.isFullscreenPresentationActive,
                  coordinator.isActivePlayerRoute(.live(roomID), position: position),
                  room.streamUnavailable == nil else { return false }
            return room.availableQualities.contains { $0.qn == quality }
        }
        return LiveQualityControl(
            options: room.availableQualities.map { .init(qn: $0.qn, label: $0.label) },
            current: room.currentQuality,
            select: { [weak room] quality in
                guard admitted(quality) else { return }
                Task { @MainActor [weak room] in
                    guard let room, admitted(quality) else { return }
                    await room.switchQuality(roomID: roomID, quality: quality)
                }
            }
        )
    }
}

final class LiveRoomInlineNavigationView: UIView {
    static func guardedActions(_ actions: PlayerPageNavigationActions,
                               current: @escaping @MainActor () -> Bool) -> PlayerPageNavigationActions {
        PlayerPageNavigationActions(
            onBack: { if current() { actions.onBack() } },
            onHome: { if current() { actions.onHome() } },
            onDownload: nil, onReport: nil, pageOwnsInlineNavigation: true
        )
    }

    private typealias Buttons = PlayerPageNavigationButtons
    let row = PlayerChromeButtonRow()
    private let feather = CAGradientLayer()
    var featherSize: CGSize = .zero
    private var featherVisible = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        feather.colors = [UIColor.black.withAlphaComponent(0.42).cgColor, UIColor.clear.cgColor]
        layer.addSublayer(feather)
        addSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(actions: PlayerPageNavigationActions?, hasExitChrome: Bool, controlsVisible: Bool) {
        guard let actions else {
            isHidden = true
            accessibilityElementsHidden = true
            row.reset()
            return
        }
        let visible = !hasExitChrome || controlsVisible
        let animate = window != nil && !isHidden && row.isUserInteractionEnabled != visible
        isHidden = false
        row.configure(leading: Buttons.items(actions), trailing: [], spacing: Buttons.spacing)
        row.isUserInteractionEnabled = visible
        accessibilityElementsHidden = !visible
        featherVisible = !controlsVisible
        setNeedsLayout()
        UIView.animate(withDuration: animate ? 0.18 : 0, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = visible ? 1 : 0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let padding = Buttons.inlineHorizontalPadding
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        row.frame = CGRect(x: rtl ? bounds.width - padding - Buttons.slotWidth : padding,
                           y: Buttons.topPadding, width: Buttons.slotWidth, height: Buttons.buttonSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        feather.isHidden = !featherVisible
        feather.frame = CGRect(x: rtl ? bounds.width - featherSize.width : 0, y: 0,
                               width: featherSize.width, height: featherSize.height)
        CATransaction.commit()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

@MainActor
enum LiveRoomFeedback {
    static func makeView() -> UIContentUnavailableView {
        let view = UIContentUnavailableView(configuration: UIContentUnavailableConfiguration.empty())
        view.overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black.withAlphaComponent(0.86)
        view.tintColor = .biliAccent
        return view
    }

    static func unavailable(_ refusal: LiveRoomStatusPolicy.Refusal) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.background = .clear()
        switch refusal {
        case .roundPlayWithoutStream:
            config.image = UIImage(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
            config.text = String(localized: "Round play — no stream available")
            config.secondaryText = String(localized: "The streamer is away and this room's carousel is not available to play.")
        case .roomOffline:
            config.image = UIImage(systemName: "antenna.radiowaves.left.and.right.slash")
            config.text = String(localized: "OFFLINE")
        }
        return config
    }

    static func failure(message: String, canRetry: Bool,
                        onRetry: @escaping @MainActor () -> Void) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.background = .clear()
        config.image = UIImage(systemName: "exclamationmark.triangle.fill")
        config.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title2)
        config.imageProperties.tintColor = .systemYellow
        config.text = String(localized: "Playback Failed")
        config.textProperties.font = .preferredFont(forTextStyle: .headline)
        config.textProperties.color = .white
        config.secondaryText = message
        config.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        config.secondaryTextProperties.color = .white.withAlphaComponent(0.82)
        config.secondaryTextProperties.numberOfLines = 3
        config.button = .filled()
        config.button.buttonSize = .small
        config.button.title = String(localized: "Retry")
        config.buttonProperties.isEnabled = canRetry
        config.buttonProperties.primaryAction = UIAction { _ in
            if canRetry { onRetry() }
        }
        return config
    }
}
