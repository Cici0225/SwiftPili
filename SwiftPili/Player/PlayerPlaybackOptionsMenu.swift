import UIKit

@MainActor
enum PlayerPlaybackOptionsMenu {
    static func playback(player: PlayerViewModel, admit: @escaping @MainActor () -> Bool) -> [UIMenuElement] {
        guard player.mode.supportsPlaybackRate else { return [] }
        let speed = PlayerMoreUIMenuBuilder.speedMenu(player: player, showsCurrent: false, actionAdmission: admit)
        if player.mode == .offline { return speed.children }
        var items: [UIMenuElement] = []
        if player.mode.usesOnlineVODServices {
            if !player.availableQualities.isEmpty {
                items.append(PlayerMoreUIMenuBuilder.resolutionMenu(player: player, showsCurrent: false,
                                                                    actionAdmission: admit))
            }
            if player.availableAudioTiers.count > 1 {
                let tiers = player.availableAudioTiers.map { tier in
                    UIAction(title: tier.label, state: tier == player.playingAudioTier ? .on : .off) { _ in
                        Task { @MainActor in
                            guard admit(), player.availableAudioTiers.contains(tier) else { return }
                            await player.switchAudioQuality(tier)
                        }
                    }
                }
                items.append(UIMenu(title: String(localized: "Audio Quality"), image: UIImage(systemName: "waveform"),
                                    children: tiers))
            }
        }
        items.append(speed)
        return items
    }

    static func live(_ control: LiveQualityControl, admit: @escaping @MainActor () -> Bool) -> [UIMenuElement] {
        control.options.map { option in
            UIAction(title: option.label, state: option.qn == control.current ? .on : .off) { _ in
                guard admit() else { return }
                control.select(option.qn)
            }
        }
    }

    static func cast(admit: @escaping @MainActor () -> Bool) -> [UIMenuElement] {
        let controller = PlayerCastingController.shared
        var airPlay: String?, dlna: String?
        switch controller.state {
        case .castingAirPlay(let name): airPlay = name
        case .castingDLNA(let device): dlna = device.friendlyName
        default: break
        }
        let air = UIAction(title: String(localized: "AirPlay Video") + (airPlay.map { " (\($0))" } ?? ""),
                           image: UIImage(systemName: "airplayvideo"), state: airPlay == nil ? .off : .on) { _ in
            guard admit() else { return }
            controller.beginAirPlaySelectionAndPresentSystemPicker()
        }
        air.accessibilityIdentifier = "player.castQuickAirPlay"
        let lan = UIAction(title: String(localized: "LAN TV (DLNA)") + (dlna.map { " (\($0))" } ?? ""),
                           image: UIImage(systemName: "tv"), state: dlna == nil ? .off : .on) { _ in
            guard admit() else { return }
            controller.presentPicker()
        }
        lan.accessibilityIdentifier = "player.castQuickDLNA"
        var items: [UIMenuElement] = [air, lan]
        if controller.isActiveCasting {
            let end = UIAction(title: String(localized: "End Casting"), image: UIImage(systemName: "xmark.circle"),
                               attributes: .destructive) { _ in
                guard admit(), controller.isActiveCasting else { return }
                controller.requestDisconnectFromUI()
            }
            end.accessibilityIdentifier = "player.castQuickEnd"
            items.append(UIMenu(options: .displayInline, children: [end]))
        }
        return items
    }
}

@MainActor
final class PlayerLandscapeStatusView: UIStackView {
    private static var monitorCount = 0
    private static var ownsMonitoring = false
    private let time = UILabel()
    private let battery = UIImageView()
    private let percent = UILabel()
    private var timer: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alignment = .center
        spacing = 3
        for label in [time, percent] {
            label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
                for: .monospacedDigitSystemFont(ofSize: 13, weight: .medium))
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .white.withAlphaComponent(0.9)
        }
        battery.tintColor = time.textColor
        battery.isAccessibilityElement = false
        addArrangedSubview(time)
        setCustomSpacing(8, after: time)
        addArrangedSubview(battery)
        addArrangedSubview(percent)
        refresh()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let textWidth = time.intrinsicContentSize.width + (percent.isHidden ? 0 : percent.intrinsicContentSize.width + 3)
        return CGSize(width: ceil(textWidth + battery.intrinsicContentSize.width + 8), height: 44)
    }

    var reservedWidth: CGFloat {
        let maximum = ("100%" as NSString).size(withAttributes: [.font: percent.font as Any]).width
        return ceil(time.intrinsicContentSize.width + battery.intrinsicContentSize.width + maximum + 11)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, timer == nil {
            if Self.monitorCount == 0 {
                Self.ownsMonitoring = !UIDevice.current.isBatteryMonitoringEnabled
                if Self.ownsMonitoring { UIDevice.current.isBatteryMonitoringEnabled = true }
            }
            Self.monitorCount += 1
            NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                name: UIDevice.batteryLevelDidChangeNotification, object: nil)
            let scheduled = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            scheduled.tolerance = 5.0
            timer = scheduled
            refresh()
        } else if window == nil, let timer {
            timer.invalidate()
            self.timer = nil
            NotificationCenter.default.removeObserver(self, name: UIDevice.batteryLevelDidChangeNotification, object: nil)
            Self.monitorCount -= 1
            if Self.monitorCount == 0, Self.ownsMonitoring { UIDevice.current.isBatteryMonitoringEnabled = false }
        }
    }

    @objc private func refresh() {
        update(date: Date(), level: UIDevice.current.batteryLevel)
    }

    func update(date: Date, level: Float) {
        time.text = date.formatted(.dateTime.hour().minute())
        let value = level.isFinite && level >= 0 ? Int(min(1, level) * 100) : nil
        percent.text = value.map { "\($0)%" }
        percent.isHidden = value == nil
        let bucket = ((value ?? 50) + 12) / 25 * 25
        battery.image = UIImage(systemName: "battery.\(bucket)percent")
        invalidateIntrinsicContentSize()
        superview?.setNeedsLayout()
    }
}

enum DetailDanmakuEntryPolicy {
    static func chromeShowsToggle(
        usesOnlineVODServices: Bool,
        hasOfflineDanmaku: Bool = false
    ) -> Bool {
        usesOnlineVODServices || hasOfflineDanmaku
    }

    static func chromeShowsSettings(
        usesOnlineVODServices: Bool,
        hasOfflineDanmaku: Bool = false,
        danmakuEnabled: Bool,
        isFullscreen: Bool
    ) -> Bool {
        (usesOnlineVODServices || hasOfflineDanmaku) && danmakuEnabled && isFullscreen
    }

    static func chromeShowsSendEntry(
        usesOnlineVODServices: Bool,
        danmakuEnabled: Bool,
        isLoggedIn: Bool,
        isFullscreen: Bool
    ) -> Bool {
        usesOnlineVODServices && danmakuEnabled && isLoggedIn && isFullscreen
    }

    static func chromeShowsLoginToSend(
        usesOnlineVODServices: Bool,
        danmakuEnabled: Bool,
        isLoggedIn: Bool,
        isFullscreen: Bool
    ) -> Bool {
        usesOnlineVODServices && danmakuEnabled && !isLoggedIn && isFullscreen
    }
}
