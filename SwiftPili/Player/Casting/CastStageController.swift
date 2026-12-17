import Observation
import UIKit

@MainActor
protocol CastStageSource: AnyObject {
    var sessionGeneration: UInt64 { get }
    var state: PlayerCastState { get }
    var availableQualities: [(id: Int, desc: String)] { get }
    var selectedQuality: Int { get }
    var remoteVolume: Int { get }
    var remoteCurrentTime: TimeInterval { get }
    var remoteDuration: TimeInterval { get }
    var remoteIsPlaying: Bool { get }
    func selectQuality(_ qn: Int)
    func togglePlayPause()
    func seek(to seconds: TimeInterval)
    func stepSeek(by delta: TimeInterval)
    func setVolume(_ volume: Int)
    func beginAirPlaySelectionAndPresentSystemPicker()
    func presentPicker()
    func requestDisconnectFromUI()
}

extension PlayerCastingController: CastStageSource {}

final class CastStageController: UIViewController {
    struct Configuration: Equatable {
        var coverURL: String?
        var isLive = false
        var insets: PlayerChromeInsets = .zero
        var fullscreen = false
        var reduceMotion = false
        var reservedLeading: CGFloat = 0
    }

    private struct Session: Equatable {
        let generation: UInt64
        let state: PlayerCastState

        var airPlay: Bool { if case .castingAirPlay = state { true } else { false } }
        var dlna: Bool { if case .castingDLNA = state { true } else { false } }
        var connecting: Bool { if case .connecting = state { true } else { false } }
        var failure: String? { if case .failed(let message) = state { message } else { nil } }
    }

    private struct Quality: Equatable {
        let id: Int
        let desc: String
    }

    private struct Snapshot {
        let session: Session
        let qualities: [Quality]
        let selected: Int
        let volume: Int
        let duration: Double
        let time: Double
        let playing: Bool

        static func seconds(_ value: Double) -> Double {
            value.isFinite ? min(604_800, max(0, value)) : 0
        }
    }

    private let source: any CastStageSource
    private let stage = CastStageView()
    private var config = Configuration()
    private var snapshot: Snapshot?
    private var revision = 0
    private var retired = false
    private var visible = false
    private var lastAirPlay = false
    private var draft: Double?
    private var onBack: (() -> Void)?
    private var toggleFullscreen: (() -> Void)?
    private weak var popover: CastVolumeController?
    private var followsSystemMotion = false

    init(source: any CastStageSource) {
        self.source = source
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = stage }

    override func viewDidLoad() {
        super.viewDidLoad()
        for button in [stage.back, stage.fullscreen, stage.volume, stage.switchDevice, stage.disconnect,
                       stage.play, stage.backward, stage.forward] {
            button.addTarget(self, action: #selector(activate(_:)), for: .touchUpInside)
        }
    }

    func bind(coverURL: String?, isLive: Bool, chromeInsets: PlayerChromeInsets,
              isFullscreen: Bool, reservesInlineLeadingNavigationSlot: Bool = false,
              onBack: (() -> Void)? = nil, onToggleFullscreen: (() -> Void)? = nil) {
        guard !retired else { return }
        followsSystemMotion = true
        configure(.init(coverURL: coverURL, isLive: isLive, insets: chromeInsets,
                        fullscreen: isFullscreen, reduceMotion: UIAccessibility.isReduceMotionEnabled,
                        reservedLeading: reservesInlineLeadingNavigationSlot ? PlayerPageNavigationButtons.slotWidth : 0),
                  onBack: onBack, toggleFullscreen: onToggleFullscreen)
    }

    @objc private func motionChanged() {
        guard visible, followsSystemMotion, !retired else { return }
        var next = config
        next.reduceMotion = UIAccessibility.isReduceMotionEnabled
        configure(next, onBack: onBack, toggleFullscreen: toggleFullscreen)
    }

    func configure(_ next: Configuration, onBack: (() -> Void)? = nil, toggleFullscreen: (() -> Void)? = nil) {
        guard !retired else { return }
        let changed = config != next || (self.onBack == nil) != (onBack == nil)
            || (self.toggleFullscreen == nil) != (toggleFullscreen == nil)
        config = next
        self.onBack = onBack
        self.toggleFullscreen = toggleFullscreen
        if changed, visible { refresh(force: true) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired, !visible else { return }
        visible = true
        if followsSystemMotion { config.reduceMotion = UIAccessibility.isReduceMotionEnabled }
        NotificationCenter.default.addObserver(self, selector: #selector(motionChanged),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        refresh(force: true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        suspend()
    }

    func detach() {
        retired = true
        suspend()
        onBack = nil
        toggleFullscreen = nil
        stage.cover.resetCover()
    }

    private func suspend() {
        NotificationCenter.default.removeObserver(self, name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        visible = false
        revision &+= 1
        snapshot = nil
        stage.quality.menu = nil
        stage.stopPulse()
        resetInteractions()
    }

    private func resetInteractions() {
        draft = nil
        stage.seek.reset()
        popover?.detach()
        popover?.dismiss(animated: false)
        popover = nil
    }

    private var session: Session { Session(generation: source.sessionGeneration, state: source.state) }

    private func admits(_ value: Session) -> Bool {
        visible && snapshot?.session == value && value == session && value.state != .idle
    }

    private func refresh(force: Bool = false) {
        revision &+= 1
        let token = revision
        let next = withObservationTracking {
            Snapshot(session: session, qualities: source.availableQualities.map { Quality(id: $0.id, desc: $0.desc) },
                     selected: source.selectedQuality, volume: min(100, max(0, source.remoteVolume)),
                     duration: Snapshot.seconds(source.remoteDuration), time: Snapshot.seconds(source.remoteCurrentTime),
                     playing: source.remoteIsPlaying)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.revision == token, self.visible else { return }
                self.refresh()
            }
        }
        let previous = snapshot
        let changedSession = previous?.session != next.session
        snapshot = next
        if changedSession { resetInteractions() }
        if changedSession || force {
            if next.session.airPlay || next.session.dlna { lastAirPlay = next.session.airPlay }
            stage.configure(config, state: next.session.state, hasBack: onBack != nil, hasToggle: toggleFullscreen != nil)
        }
        if changedSession || previous?.qualities != next.qualities || previous?.selected != next.selected {
            configureMenu(next)
        }
        if changedSession || previous?.volume != next.volume {
            if let popover { popover.update(next.volume) }
            else { stage.displayVolume(next.volume) }
        }
        if changedSession || previous?.playing != next.playing { stage.displayPlayback(next.playing) }
        renderTime(next)
    }

    private func configureMenu(_ value: Snapshot) {
        let button = stage.quality
        button.isHidden = value.qualities.isEmpty || value.session.failure != nil
        button.menu = nil
        stage.setNeedsLayout()
        guard !button.isHidden else { return }
        let label = value.qualities.first { $0.id == value.selected }?.desc
            ?? PlayerViewModel.qualityMap[value.selected] ?? String(localized: "Quality")
        button.setTitle(label, for: .normal)
        button.accessibilityValue = label
        let current = value.session
        button.menu = UIMenu(children: value.qualities.map { item in
            UIAction(title: item.desc, state: item.id == value.selected ? .on : .off) { [weak self] _ in
                guard let self, admits(current), source.availableQualities.contains(where: { $0.id == item.id }) else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                source.selectQuality(item.id)
            }
        })
    }

    private func renderTime(_ value: Snapshot) {
        let current = value.session
        let canSeek = (current.airPlay || current.dlna) && !config.isLive && value.duration > 0
        if !canSeek { draft = nil }
        let time = min(draft ?? value.time, value.duration > 0 ? value.duration : 604_800)
        let total = value.duration > 0 ? FormatUtils.duration(Int(value.duration)) : "--:--"
        stage.time.text = "\(FormatUtils.duration(Int(time))) / \(total)"
        stage.backward.isEnabled = canSeek
        stage.forward.isEnabled = canSeek
        stage.seek.alpha = canSeek ? 1 : 0.45
        stage.seek.configure(.init(
            progress: value.duration > 0 ? time / value.duration : 0,
            scrubbing: draft != nil, buffering: current.connecting && !config.isLive,
            accent: .biliAccent, reduceMotion: config.reduceMotion, enabled: canSeek,
            onScrub: { [weak self] fraction in
                guard let self, admits(current), let latest = snapshot, !config.isLive else { return }
                draft = fraction * latest.duration
                renderTime(latest)
            }, onCommit: { [weak self] in
                guard let self, admits(current), let target = draft else { return }
                draft = nil
                let duration = Snapshot.seconds(source.remoteDuration)
                guard !config.isLive, duration > 0 else { refresh(); return }
                source.seek(to: min(target, duration))
                refresh()
            }, onCancel: { [weak self] in
                // Reset and session replacement already discard the draft before reconfiguring the bar.
                guard let self, draft != nil, admits(current) else { return }
                draft = nil
                refresh()
            }))
    }

    @objc private func activate(_ sender: UIButton) {
        guard let current = snapshot?.session, admits(current), !sender.isHidden, sender.isEnabled else { return }
        if sender === stage.fullscreen || (sender === stage.back && config.fullscreen) { toggleFullscreen?(); return }
        if sender === stage.back { onBack?(); return }
        UIImpactFeedbackGenerator(style: sender === stage.disconnect ? .medium : .light).impactOccurred()
        if sender === stage.disconnect { source.requestDisconnectFromUI(); return }
        if sender === stage.switchDevice {
            if current.airPlay || (current.failure != nil && lastAirPlay) {
                source.beginAirPlaySelectionAndPresentSystemPicker()
            } else { source.presentPicker() }
            return
        }
        guard current.dlna || current.airPlay else { return }
        if sender === stage.volume, current.dlna { showVolume(current) }
        else if sender === stage.play { source.togglePlayPause() }
        else if !config.isLive, Snapshot.seconds(source.remoteDuration) > 0 {
            source.stepSeek(by: sender === stage.backward ? -15 : 15)
        }
    }

    private func showVolume(_ current: Session) {
        guard presentedViewController == nil, view.window != nil else { return }
        let panel = CastVolumeController(anchor: stage.volume)
        popover = panel
        panel.onPreview = { [weak self] volume in
            guard let self, admits(current) else { return }
            stage.displayVolume(volume)
        }
        panel.onCommit = { [weak self] volume in
            guard let self, admits(current) else { return }
            source.setVolume(volume)
        }
        panel.update(source.remoteVolume)
        present(panel, animated: !config.reduceMotion)
    }
}
