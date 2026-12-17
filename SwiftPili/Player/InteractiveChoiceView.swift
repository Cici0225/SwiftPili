import Observation
import UIKit

private final class InteractiveChoiceScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIButton || super.touchesShouldCancel(in: view)
    }
}

private final class InteractiveQuestionHeader: UIView {
    private let title = UILabel()
    private let timer = UILabel()
    private let ring = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .black.withAlphaComponent(0.55)
        layer.borderWidth = 0.75
        layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        title.textColor = .white
        title.textAlignment = .center
        title.numberOfLines = 2
        addSubview(title)
        timer.textColor = .white
        timer.font = .monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        timer.adjustsFontSizeToFitWidth = true
        timer.textAlignment = .center
        addSubview(timer)
        let track = CAShapeLayer()
        for shape in [track, ring] {
            shape.path = UIBezierPath(arcCenter: CGPoint(x: 12, y: 12), radius: 10.75,
                startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            shape.fillColor = nil
            shape.strokeColor = (shape === ring ? UIColor.biliAccent : UIColor.white.withAlphaComponent(0.24)).cgColor
            shape.lineWidth = 2.5
            shape.lineCap = .round
            timer.layer.addSublayer(shape)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title text: String?, countdown: Bool, fullscreen: Bool) {
        title.text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        title.isHidden = title.text?.isEmpty != false
        title.font = UIFontMetrics(forTextStyle: fullscreen ? .subheadline : .caption1)
            .scaledFont(for: .systemFont(ofSize: fullscreen ? 15 : 12, weight: .semibold))
        timer.isHidden = !countdown
        isHidden = title.isHidden && timer.isHidden
        setNeedsLayout()
    }

    func updateTimer(progress: Double, remaining: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = progress.isFinite ? min(1, max(0, progress)) : 0
        CATransaction.commit()
        timer.text = String(format: "%.0f", remaining.isFinite ? max(0, ceil(remaining)) : 0)
    }

    private var offset: CGFloat { timer.isHidden ? 0 : (title.isHidden ? 24 : 32) }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = title.sizeThatFits(CGSize(width: max(0, size.width - 28 - offset), height: size.height))
        return CGSize(width: min(size.width, text.width + offset + 28), height: max(timer.isHidden ? 0 : 24, text.height) + 14)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        timer.frame = CGRect(x: 14, y: bounds.midY - 12, width: 24, height: 24)
        title.frame = CGRect(x: 14 + offset, y: 7, width: max(0, bounds.width - 28 - offset), height: max(0, bounds.height - 14))
    }
}

struct InteractiveChoiceDisplay: Equatable {
    let generation: UInt64
    let edgeID: Int?
    let question: SteinEdgeInfo.Question?
    let choices: [SteinEdgeInfo.Choice]
    let variables: [InteractiveVideoController.VisibleVariable]
    let countdown: Bool
    let awaitingEnd: Bool
    let canvas: CGSize
    let scaleMode: VideoScaleMode
    let resolution: String
    let portrait: Bool
    let portraitHint: Bool?
    let fullscreen: Bool
    let immersive: Bool
    let layout: InteractiveChoiceOverlayLayout

    var usesCanvas: Bool {
        question?.type == 2 && choices.contains { $0.x != nil && $0.y != nil }
    }

    @MainActor func select(_ choice: SteinEdgeInfo.Choice, in story: InteractiveVideoController) {
        guard generation == story.sessionGeneration, edgeID == story.currentEdgeId,
              let question, question == story.activeQuestion, story.visibleChoices.contains(choice),
              !story.isSwitchingBranch else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        story.selectChoice(choice)
    }
}

final class InteractiveChoiceView: UIView {
    private let shade = CAGradientLayer()
    private let scroll = InteractiveChoiceScrollView()
    private let header = InteractiveQuestionHeader()
    private let tree = UIButton(type: .system)
    private var variables: [UILabel] = []
    private var display: InteractiveChoiceDisplay?
    private(set) var buttons: [UIButton] = []
    var onTree: (() -> Void)?
    var onChoice: ((SteinEdgeInfo.Choice) -> Void)?
    var onWindowChange: (() -> Void)?

    private struct Playback {
        let clock: PlaybackClockState
        let session: PlayerSessionState
        let ownership: PlayerRouteOwnershipCoordinator
        let owner: PlayerOwnerLease?
        let story: InteractiveVideoController
        let generation: UInt64

        @MainActor var isCurrent: Bool {
            guard let owner else { return false }
            return generation == story.sessionGeneration && owner == ownership.currentOwnerLease
                && story.isActive(for: owner, aid: session.currentAid)
        }
    }
    private var playback: Playback?
    private var observationID: UInt64 = 0

    func bindPlayback(clock: PlaybackClockState, session: PlayerSessionState,
                      ownership: PlayerRouteOwnershipCoordinator, owner: PlayerOwnerLease?,
                      story: InteractiveVideoController) {
        if let playback, playback.clock === clock, playback.session === session,
           playback.ownership === ownership, playback.owner == owner,
           playback.story === story, playback.generation == story.sessionGeneration { return }
        playback = Playback(clock: clock, session: session, ownership: ownership, owner: owner,
                            story: story, generation: story.sessionGeneration)
        restartObservation()
    }

    func unbindPlayback() {
        observationID &+= 1
        playback = nil
        onTree = nil
        onChoice = nil
        isHidden = true
        display = nil
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        updateVariables([])
        scroll.contentOffset = .zero
        scroll.isHidden = true
        shade.isHidden = true
        header.isHidden = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        restartObservation()
        onWindowChange?()
    }

    private func restartObservation() {
        observationID &+= 1
        guard window != nil, playback != nil else { return }
        // Defer the initial question activation until the mount transaction has finished.
        Task { @MainActor [weak self, observationID] in self?.syncProgress(observationID) }
    }

    private func syncProgress(_ id: UInt64) {
        guard id == observationID, window != nil, let playback else { return }
        let sample = withObservationTracking { () -> (TimeInterval, TimeInterval, Bool)? in
            guard playback.isCurrent else { return nil }
            return (playback.clock.mediaTime, playback.clock.duration, playback.session.isPlaying)
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncProgress(id) }
        }
        guard let (time, duration, playing) = sample else { return }
        playback.story.updatePlaybackProgress(mediaTime: time, duration: duration, isPlaying: playing)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        clipsToBounds = true
        shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.45).cgColor,
                        UIColor.black.withAlphaComponent(0.72).cgColor]
        shade.isHidden = true
        layer.addSublayer(shade)
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delaysContentTouches = false
        scroll.showsHorizontalScrollIndicator = false
        header.accessibilityIdentifier = "player.interactiveQuestion"
        addSubview(scroll)
        addSubview(header)
        var config = Self.capsule(title: String(localized: "Story Tree"), size: 12, highlighted: false)
        config.image = UIImage(systemName: "point.3.connected.trianglepath.dotted")
        config.preferredSymbolConfigurationForImage = .init(pointSize: 12, weight: .semibold)
        config.imagePadding = 5
        config.contentInsets = .init(top: 6, leading: 11, bottom: 6, trailing: 11)
        tree.configuration = config
        tree.accessibilityIdentifier = "player.storyTreeButton"
        tree.addTarget(self, action: #selector(openTree), for: .touchUpInside)
        addSubview(tree)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func capsule(title: String, size: CGFloat, highlighted: Bool) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.titleAlignment = .center
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = .init { incoming in
            var result = incoming
            result.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: size, weight: .semibold))
            return result
        }
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        config.background.strokeWidth = highlighted ? 1.5 : 0.9
        config.background.strokeColor = highlighted ? .biliAccent : .white.withAlphaComponent(0.28)
        config.contentInsets = .init(top: 7, leading: 12, bottom: 7, trailing: 12)
        return config
    }

    func configure(_ next: InteractiveChoiceDisplay, progress: Double, remaining: Double, reduceMotion: Bool) {
        header.updateTimer(progress: progress, remaining: remaining)
        guard display != next else { return }
        let previous = display
        display = next
        shade.isHidden = !next.awaitingEnd || next.usesCanvas || next.choices.isEmpty
        header.configure(title: next.question?.title, countdown: next.countdown, fullscreen: next.fullscreen)
        if previous?.question != next.question || previous?.choices != next.choices ||
            previous?.generation != next.generation || previous?.edgeID != next.edgeID {
            buttons.forEach { $0.removeFromSuperview() }
            scroll.contentOffset = .zero
            buttons = next.choices.map { choice in
                let button = UIButton(type: .system)
                button.accessibilityIdentifier = "player.interactiveChoice.\(choice.id)"
                button.addTarget(self, action: #selector(pick(_:)), for: .touchUpInside)
                scroll.addSubview(button)
                return button
            }
        }
        let compact = next.usesCanvas || !next.fullscreen
        for (button, choice) in zip(buttons, next.choices) {
            var config = Self.capsule(title: choice.option, size: compact ? 13 : 15,
                                      highlighted: next.countdown && choice.isDefaultChoice)
            if !next.usesCanvas {
                let horizontal: CGFloat = compact ? 14 : 18
                let vertical: CGFloat = compact ? 7 : 9
                config.contentInsets = .init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
            }
            button.configuration = config
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.textAlignment = .center
        }
        if previous?.variables != next.variables { updateVariables(next.variables) }
        setNeedsLayout()
        if let previous, previous.layout != next.layout, !reduceMotion, window != nil {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }

    private func updateVariables(_ values: [InteractiveVideoController.VisibleVariable]) {
        while variables.count > values.count { variables.removeLast().removeFromSuperview() }
        for (i, value) in values.enumerated() {
            if i == variables.count {
                let label = UILabel()
                label.backgroundColor = .black.withAlphaComponent(0.55)
                label.textAlignment = .center
                label.layer.borderWidth = 0.75
                label.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                label.clipsToBounds = true
                addSubview(label)
                variables.append(label)
            }
            let text = NSMutableAttributedString(string: value.name + "  ", attributes: [
                .foregroundColor: UIColor.white.withAlphaComponent(0.85), .font: UIFont.preferredFont(forTextStyle: .caption2)
            ])
            text.append(NSAttributedString(string: value.formattedValue, attributes: [
                .foregroundColor: UIColor.biliAccent, .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
            ]))
            variables[i].attributedText = text
        }
    }

    private var acceptsInput: Bool {
        guard !isHidden, isUserInteractionEnabled, alpha > 0.01, display != nil else { return false }
        guard let playback else { return true }
        return window != nil && playback.isCurrent && display?.generation == playback.generation
    }

    @objc private func openTree() {
        guard acceptsInput, let onTree else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTree()
    }

    @objc private func pick(_ sender: UIButton) {
        guard acceptsInput, let display, let index = buttons.firstIndex(of: sender) else { return }
        onChoice?(display.choices[index])
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard acceptsInput, bounds.contains(point) else { return false }
        if tree.frame.contains(point) { return true }
        guard !scroll.isHidden, scroll.frame.contains(point) else { return false }
        // Only a genuinely scrollable list owns the gaps between its buttons.
        if scroll.isScrollEnabled { return true }
        let local = scroll.convert(point, from: self)
        return buttons.contains { $0.frame.contains(local) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let state = display else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
        let inset = state.layout.pillTrailingPadding
        let right = max(0, bounds.width - inset)
        let size = tree.sizeThatFits(bounds.size)
        let width = min(size.width, right)
        tree.frame = CGRect(x: rtl ? inset : right - width, y: state.layout.pillTopPadding,
                            width: width, height: size.height)
        var top = tree.frame.maxY + 6
        for label in variables {
            let size = label.sizeThatFits(bounds.size)
            let width = min(right, size.width + 18)
            label.frame = CGRect(x: rtl ? inset : right - width, y: top, width: width, height: size.height + 8)
            label.layer.cornerRadius = label.bounds.height / 2
            top = label.frame.maxY + 4
        }
        scroll.isHidden = buttons.isEmpty || bounds.isEmpty
        guard !scroll.isHidden else { return }
        if state.usesCanvas { layoutCanvas(state) } else { layoutStack(state) }
    }

    private var rtl: Bool { effectiveUserInterfaceLayoutDirection == .rightToLeft }

    private var accessories: CGRect {
        variables.reduce(tree.frame) { $0.union($1.frame) }
    }

    private func besideAccessories(in rect: CGRect) -> CGRect {
        let left = rtl ? max(rect.minX, accessories.maxX + 8) : rect.minX
        let right = rtl ? rect.maxX : min(rect.maxX, accessories.minX - 8)
        return CGRect(x: left, y: rect.minY, width: max(0, right - left), height: rect.height)
    }

    private func layoutCanvas(_ state: InteractiveChoiceDisplay) {
        let picture = PlayerDanmakuPicture.rect(in: bounds.size, scaleMode: state.scaleMode,
            resolution: state.resolution, isPortraitContent: state.portrait, portraitHint: state.portraitHint)
        scroll.frame = bounds
        scroll.contentSize = bounds.size
        scroll.isScrollEnabled = false
        scroll.contentOffset = .zero
        guard picture.width > 1, picture.height > 1 else {
            scroll.isHidden = true
            header.frame = .zero
            return
        }
        layoutCanvasHeader(in: picture)
        var obstacles = [tree.frame] + variables.map(\.frame)
        if !header.isHidden { obstacles.append(header.frame) }
        let width = min(picture.width, max(116, min(220, picture.width * 0.44)))
        for (button, choice) in zip(buttons, state.choices) {
            let x = choice.x.map { CGFloat($0) / max(1, state.canvas.width) } ?? 0.5
            let y = choice.y.map { CGFloat($0) / max(1, state.canvas.height) } ?? 0.72
            let size = button.sizeThatFits(CGSize(width: width, height: picture.height))
            let w = min(width, max(72, size.width))
            let h = min(picture.height, max(36, size.height))
            let dx = max(w / 2, min(picture.width * 0.46, width / 2 + 8))
            let dy = min(picture.height / 2, max(h / 2, min(32, picture.height * 0.16)))
            let mapped = CGRect(x: picture.minX + min(max(dx, x * picture.width), picture.width - dx) - w / 2,
                                y: picture.minY + min(max(dy, y * picture.height), picture.height - dy) - h / 2,
                                width: w, height: h)
            button.frame = canvasFrame(mapped, in: picture, avoiding: obstacles)
            obstacles.append(button.frame)
        }
    }

    private func canvasFrame(_ mapped: CGRect, in picture: CGRect, avoiding obstacles: [CGRect]) -> CGRect {
        guard obstacles.contains(where: { $0.intersects(mapped) }) else { return mapped }
        // Keep the authored horizontal position and use the closest free vertical slot.
        let slots = obstacles.flatMap { [$0.maxY + 4, $0.minY - mapped.height - 4] }
        let candidates = slots.map { mapped.offsetBy(dx: 0, dy: $0 - mapped.minY) }
        return candidates.filter { candidate in
            picture.contains(candidate) && !obstacles.contains(where: { $0.intersects(candidate) })
        }.min { abs($0.minY - mapped.minY) < abs($1.minY - mapped.minY) } ?? mapped
    }

    private func layoutCanvasHeader(in picture: CGRect) {
        let strip = bounds.insetBy(dx: min(12, bounds.width / 2), dy: 0)
        var size = header.sizeThatFits(strip.size)
        var frame = CGRect(x: strip.midX - size.width / 2, y: picture.minY + 14,
                           width: size.width, height: size.height)
        if frame.intersects(accessories) {
            let free = besideAccessories(in: strip)
            if free.width >= 128 {
                size = header.sizeThatFits(free.size)
                frame = CGRect(x: free.midX - size.width / 2, y: frame.minY, width: size.width, height: size.height)
            } else {
                frame.origin.y = accessories.maxY + 6
            }
        }
        frame.origin.y = max(0, min(frame.minY, bounds.height - frame.height))
        header.frame = frame
    }

    private func layoutStack(_ state: InteractiveChoiceDisplay) {
        let insets = state.layout
        let minRow: CGFloat = state.fullscreen ? 62 : 50
        let gapBelowTitle: CGFloat = state.fullscreen ? 12 : 8
        var region = CGRect(x: rtl ? insets.stackedTrailingPadding : insets.stackedLeadingPadding, y: 0,
                            width: max(0, bounds.width - insets.stackedLeadingPadding - insets.stackedTrailingPadding),
                            height: max(0, bounds.height - insets.stackedBottomPadding))
        let below = accessories.maxY + 6
        let beside = besideAccessories(in: region)
        var titleRegion = region
        var title = header.sizeThatFits(region.size)
        var headroom = header.isHidden ? 0 : title.height + gapBelowTitle
        var top = below + headroom
        // Share the accessory row with the header before sacrificing a grid column.
        if region.height < top + minRow, beside.width >= 110 {
            titleRegion = beside
            title = header.sizeThatFits(beside.size)
            headroom = header.isHidden ? 0 : title.height + gapBelowTitle
            if region.height < below + minRow {
                region = beside
                top = headroom
            } else {
                top = max(below, headroom)
            }
        }
        top = min(top, max(0, bounds.height - minRow))
        let bottom = min(bounds.height, max(region.height, top + minRow))
        let grid = buttons.count >= 3 && !state.immersive && region.width >= 230
        let limit: CGFloat = grid ? (state.fullscreen ? 450 : 340) : (state.immersive ? 300 : (state.fullscreen ? 360 : 280))
        let width = min(region.width, limit)
        let center = region.midX
        let columns = grid ? 2 : 1
        let itemWidth = grid ? (width - 10) / 2 : width
        let gap: CGFloat = grid ? 8 : (state.fullscreen ? 10 : 7)
        var height: CGFloat = 0
        for start in stride(from: 0, to: buttons.count, by: columns) {
            let row = buttons[start..<min(buttons.count, start + columns)]
            let measured = row.map { $0.sizeThatFits(CGSize(width: itemWidth, height: .greatestFiniteMagnitude)).height }.max() ?? 0
            let rowHeight = max(minRow, measured)
            for (column, button) in row.enumerated() {
                let index = rtl ? columns - column - 1 : column
                button.frame = CGRect(x: CGFloat(index) * (itemWidth + 10), y: height, width: itemWidth, height: rowHeight)
            }
            height += rowHeight + gap
        }
        height -= gap
        let visible = min(height, bottom - top)
        let offset = min(max(0, scroll.contentOffset.y), height - visible)
        scroll.frame = CGRect(x: center - width / 2, y: bottom - visible, width: width, height: visible)
        scroll.contentSize = CGSize(width: width, height: height)
        scroll.isScrollEnabled = height > visible
        scroll.contentOffset = CGPoint(x: 0, y: offset)
        header.frame = CGRect(x: titleRegion.midX - title.width / 2, y: max(0, scroll.frame.minY - headroom),
                              width: title.width, height: min(title.height, scroll.frame.minY))
    }
}
