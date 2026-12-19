import UIKit

extension SetupWizardPageController {
    func detailLayoutCard() -> UIView {
        card(String(localized: "iPad Detail Layout"), icon: "rectangle.split.2x1", rows: [
            choice(String(localized: "Hero First"), selected: !settings.detailStartsInStage) { [settings] in
                settings.detailStartsInStage = false
            },
            choice(String(localized: "Direct Stage"), selected: settings.detailStartsInStage) { [settings] in
                settings.detailStartsInStage = true
            },
        ])
    }
}

// MARK: - Live Miniature Home Preview

@MainActor
final class SetupWizardHomePreviewCard: UIView {
    private let ambientLayer = CAGradientLayer()
    private let container = UIStackView()
    private let navRow = UIStackView()
    private let activeTabPill = UIView()
    private let secondaryTabPill = UIView()
    private let avatarDot = UIView()
    private let feedStack = UIStackView()
    private var accentColor: UIColor = .biliAccent

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = AppRadius.panel
        layer.cornerCurve = .continuous
        clipsToBounds = true
        layer.borderWidth = AppStroke.hairlineWidth
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Live Preview")

        ambientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        ambientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        ambientLayer.locations = [0.0, 0.55, 1.0]
        layer.addSublayer(ambientLayer)

        container.axis = .vertical
        container.spacing = 10
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        navRow.axis = .horizontal
        navRow.alignment = .center
        navRow.spacing = 8
        activeTabPill.layer.cornerRadius = 5
        secondaryTabPill.layer.cornerRadius = 5
        secondaryTabPill.backgroundColor = .tertiarySystemFill
        avatarDot.layer.cornerRadius = 8
        avatarDot.backgroundColor = .tertiarySystemFill
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        navRow.addArrangedSubview(activeTabPill)
        navRow.addArrangedSubview(secondaryTabPill)
        navRow.addArrangedSubview(spacer)
        navRow.addArrangedSubview(avatarDot)
        NSLayoutConstraint.activate([
            activeTabPill.widthAnchor.constraint(equalToConstant: 42),
            activeTabPill.heightAnchor.constraint(equalToConstant: 10),
            secondaryTabPill.widthAnchor.constraint(equalToConstant: 32),
            secondaryTabPill.heightAnchor.constraint(equalToConstant: 10),
            avatarDot.widthAnchor.constraint(equalToConstant: 16),
            avatarDot.heightAnchor.constraint(equalToConstant: 16),
        ])

        feedStack.axis = .vertical
        feedStack.spacing = 8

        container.addArrangedSubview(navRow)
        container.addArrangedSubview(feedStack)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            container.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            container.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            container.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderAndGlow()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 140))
        CATransaction.commit()
    }

    func apply(_ settings: any SetupWizardSettings) {
        accentColor = UIColor(settings.theme.color)
        activeTabPill.backgroundColor = accentColor
        ambientLayer.isHidden = !settings.ambient
        updateBorderAndGlow()

        feedStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let ratio: CGFloat = settings.aspect == .fourByThree ? (3.0 / 4.0) : (9.0 / 16.0)
        let isEntire = settings.display == .entire

        if settings.layout == .grid {
            if settings.showsHomeHero {
                feedStack.addArrangedSubview(makeHeroCard(ratio: ratio, isEntire: isEntire))
            }
            let row = UIStackView(arrangedSubviews: [
                makeGridCard(ratio: ratio, isEntire: isEntire, duration: "12:08"),
                makeGridCard(ratio: ratio, isEntire: isEntire, duration: "04:32"),
            ])
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            feedStack.addArrangedSubview(row)
        } else {
            feedStack.addArrangedSubview(makeListRow(ratio: ratio, isEntire: isEntire, duration: "12:08"))
            feedStack.addArrangedSubview(makeListRow(ratio: ratio, isEntire: isEntire, duration: "04:32"))
            feedStack.addArrangedSubview(makeListRow(ratio: ratio, isEntire: isEntire, duration: "21:15"))
        }

        let layoutText = settings.layout == .grid ? String(localized: "Grid") : String(localized: "List")
        accessibilityValue = "\(layoutText), \(settings.aspect.label), \(settings.display.label)"
    }

    private func updateBorderAndGlow() {
        layer.borderColor = AppStroke.cardBorder(for: traitCollection).cgColor
        ambientLayer.colors = [
            accentColor.withAlphaComponent(traitCollection.userInterfaceStyle == .dark ? 0.30 : 0.18).cgColor,
            accentColor.withAlphaComponent(traitCollection.userInterfaceStyle == .dark ? 0.10 : 0.05).cgColor,
            UIColor.clear.cgColor,
        ]
    }

    private func makeCoverBox(ratio: CGFloat, isEntire: Bool, duration: String, hero: Bool) -> UIView {
        let frame = UIView()
        frame.backgroundColor = isEntire ? UIColor.black.withAlphaComponent(0.75) : accentColor.withAlphaComponent(0.22)
        frame.layer.cornerRadius = hero ? 10 : 7
        frame.layer.cornerCurve = .continuous
        frame.clipsToBounds = true

        let inner = UIView()
        inner.translatesAutoresizingMaskIntoConstraints = false
        inner.backgroundColor = accentColor.withAlphaComponent(hero ? 0.34 : 0.26)
        inner.layer.cornerRadius = isEntire ? 4 : 0
        frame.addSubview(inner)
        let insetV: CGFloat = isEntire ? (hero ? 8 : 5) : 0
        let insetH: CGFloat = isEntire ? (hero ? 14 : 9) : 0
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: frame.topAnchor, constant: insetV),
            inner.bottomAnchor.constraint(equalTo: frame.bottomAnchor, constant: -insetV),
            inner.leadingAnchor.constraint(equalTo: frame.leadingAnchor, constant: insetH),
            inner.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: -insetH),
        ])

        let playIcon = UIImageView(image: UIImage(systemName: "play.fill"))
        playIcon.tintColor = .white.withAlphaComponent(0.85)
        playIcon.contentMode = .scaleAspectFit
        playIcon.translatesAutoresizingMaskIntoConstraints = false
        inner.addSubview(playIcon)
        let iconSize: CGFloat = hero ? 20 : 12
        NSLayoutConstraint.activate([
            playIcon.centerXAnchor.constraint(equalTo: inner.centerXAnchor),
            playIcon.centerYAnchor.constraint(equalTo: inner.centerYAnchor),
            playIcon.widthAnchor.constraint(equalToConstant: iconSize),
            playIcon.heightAnchor.constraint(equalToConstant: iconSize),
        ])

        let chip = UILabel()
        chip.text = duration
        chip.font = .monospacedDigitSystemFont(ofSize: hero ? 9 : 8, weight: .semibold)
        chip.textColor = .white
        chip.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        chip.textAlignment = .center
        chip.layer.cornerRadius = 4
        chip.clipsToBounds = true
        chip.translatesAutoresizingMaskIntoConstraints = false
        frame.addSubview(chip)
        NSLayoutConstraint.activate([
            chip.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: -5),
            chip.bottomAnchor.constraint(equalTo: frame.bottomAnchor, constant: -5),
            chip.widthAnchor.constraint(greaterThanOrEqualToConstant: hero ? 34 : 28),
            chip.heightAnchor.constraint(equalToConstant: hero ? 14 : 12),
        ])

        let aspectConstraint = frame.heightAnchor.constraint(equalTo: frame.widthAnchor, multiplier: ratio)
        aspectConstraint.priority = .init(999)
        aspectConstraint.isActive = true
        return frame
    }

    private func makeSkeletonLine(widthMultiplier: CGFloat, height: CGFloat, subtle: Bool = false) -> UIView {
        let wrapper = UIView()
        let bar = UIView()
        bar.backgroundColor = subtle ? .quaternarySystemFill : .tertiarySystemFill
        bar.layer.cornerRadius = height / 2
        bar.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            bar.topAnchor.constraint(equalTo: wrapper.topAnchor),
            bar.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: height),
            bar.widthAnchor.constraint(equalTo: wrapper.widthAnchor, multiplier: widthMultiplier),
        ])
        return wrapper
    }

    private func makeHeroCard(ratio: CGFloat, isEntire: Bool) -> UIView {
        let cover = makeCoverBox(ratio: min(ratio, 0.52), isEntire: isEntire, duration: "18:40", hero: true)
        let title = makeSkeletonLine(widthMultiplier: 0.78, height: 8)
        let meta = makeSkeletonLine(widthMultiplier: 0.42, height: 6, subtle: true)
        let stack = UIStackView(arrangedSubviews: [cover, title, meta])
        stack.axis = .vertical
        stack.spacing = 5
        return stack
    }

    private func makeGridCard(ratio: CGFloat, isEntire: Bool, duration: String) -> UIView {
        let cover = makeCoverBox(ratio: ratio, isEntire: isEntire, duration: duration, hero: false)
        let title = makeSkeletonLine(widthMultiplier: 0.88, height: 7)
        let meta = makeSkeletonLine(widthMultiplier: 0.55, height: 5, subtle: true)
        let stack = UIStackView(arrangedSubviews: [cover, title, meta])
        stack.axis = .vertical
        stack.spacing = 4
        return stack
    }

    private func makeListRow(ratio: CGFloat, isEntire: Bool, duration: String) -> UIView {
        let cover = makeCoverBox(ratio: ratio, isEntire: isEntire, duration: duration, hero: false)
        cover.widthAnchor.constraint(equalToConstant: 86).isActive = true
        let lines = UIStackView(arrangedSubviews: [
            makeSkeletonLine(widthMultiplier: 0.92, height: 7),
            makeSkeletonLine(widthMultiplier: 0.68, height: 7),
            makeSkeletonLine(widthMultiplier: 0.45, height: 5, subtle: true),
        ])
        lines.axis = .vertical
        lines.spacing = 5
        let row = UIStackView(arrangedSubviews: [cover, lines])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        return row
    }
}

// MARK: - Live Miniature Player Preview

@MainActor
final class SetupWizardPlayerPreviewCard: UIView {
    private let stage = UIView()
    private let danmakuRow1 = UIView()
    private let danmakuRow2 = UIView()
    private let qualityChip = UILabel()
    private let aiChip = UILabel()
    private let sponsorChip = UIImageView()
    private let pipChip = UIImageView()
    private let energyLayer = CAShapeLayer()
    private let trackBg = UIView()
    private let trackFill = UIView()
    private let knob = UIView()
    private var accentColor: UIColor = .biliAccent

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = AppRadius.panel
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Player Preview")

        stage.backgroundColor = UIColor(white: 0.09, alpha: 1)
        stage.layer.cornerRadius = AppRadius.card
        stage.layer.cornerCurve = .continuous
        stage.clipsToBounds = true
        stage.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stage)

        let stageAspect = stage.heightAnchor.constraint(equalTo: stage.widthAnchor, multiplier: 9.0 / 16.0)
        stageAspect.priority = .init(999)
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stage.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stage.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stage.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stageAspect,
            stage.heightAnchor.constraint(lessThanOrEqualToConstant: 180),
        ])

        for (bar, yOffset, lead, width) in [(danmakuRow1, CGFloat(18), CGFloat(16), CGFloat(108)),
                                            (danmakuRow2, CGFloat(36), CGFloat(54), CGFloat(132))] {
            bar.backgroundColor = UIColor.white.withAlphaComponent(0.24)
            bar.layer.cornerRadius = 4
            bar.translatesAutoresizingMaskIntoConstraints = false
            stage.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.topAnchor.constraint(equalTo: stage.topAnchor, constant: yOffset),
                bar.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: lead),
                bar.widthAnchor.constraint(equalToConstant: width),
                bar.heightAnchor.constraint(equalToConstant: 8),
            ])
        }

        let topBadges = UIStackView(arrangedSubviews: [sponsorChip, aiChip, qualityChip])
        topBadges.axis = .horizontal
        topBadges.spacing = 6
        topBadges.alignment = .center
        topBadges.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(topBadges)

        sponsorChip.image = UIImage(systemName: "shield.lefthalf.filled")
        sponsorChip.tintColor = .systemGreen
        sponsorChip.contentMode = .scaleAspectFit
        NSLayoutConstraint.activate([
            sponsorChip.widthAnchor.constraint(equalToConstant: 14),
            sponsorChip.heightAnchor.constraint(equalToConstant: 14),
        ])

        for chip in [aiChip, qualityChip] {
            chip.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            chip.textColor = .white
            chip.textAlignment = .center
            chip.layer.cornerRadius = 5
            chip.clipsToBounds = true
        }
        aiChip.text = " AI "
        aiChip.backgroundColor = UIColor.systemPurple.withAlphaComponent(0.85)
        qualityChip.backgroundColor = UIColor.white.withAlphaComponent(0.18)

        pipChip.image = UIImage(systemName: "pip.fill")
        pipChip.tintColor = .white.withAlphaComponent(0.8)
        pipChip.contentMode = .scaleAspectFit
        pipChip.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(pipChip)

        stage.layer.addSublayer(energyLayer)

        trackBg.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        trackBg.layer.cornerRadius = 2
        trackBg.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(trackBg)

        trackFill.layer.cornerRadius = 2
        trackFill.translatesAutoresizingMaskIntoConstraints = false
        trackBg.addSubview(trackFill)

        knob.backgroundColor = .white
        knob.layer.cornerRadius = 5
        knob.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(knob)

        NSLayoutConstraint.activate([
            topBadges.topAnchor.constraint(equalTo: stage.topAnchor, constant: 10),
            topBadges.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -10),
            aiChip.heightAnchor.constraint(equalToConstant: 18),
            qualityChip.heightAnchor.constraint(equalToConstant: 18),
            pipChip.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -12),
            pipChip.bottomAnchor.constraint(equalTo: trackBg.topAnchor, constant: -8),
            pipChip.widthAnchor.constraint(equalToConstant: 16),
            pipChip.heightAnchor.constraint(equalToConstant: 16),
            trackBg.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 12),
            trackBg.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -12),
            trackBg.bottomAnchor.constraint(equalTo: stage.bottomAnchor, constant: -12),
            trackBg.heightAnchor.constraint(equalToConstant: 4),
            trackFill.leadingAnchor.constraint(equalTo: trackBg.leadingAnchor),
            trackFill.topAnchor.constraint(equalTo: trackBg.topAnchor),
            trackFill.bottomAnchor.constraint(equalTo: trackBg.bottomAnchor),
            trackFill.widthAnchor.constraint(equalTo: trackBg.widthAnchor, multiplier: 0.48),
            knob.centerYAnchor.constraint(equalTo: trackBg.centerYAnchor),
            knob.centerXAnchor.constraint(equalTo: trackFill.trailingAnchor),
            knob.widthAnchor.constraint(equalToConstant: 10),
            knob.heightAnchor.constraint(equalToConstant: 10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateEnergyCurve()
    }

    func apply(_ settings: any SetupWizardSettings) {
        accentColor = UIColor(settings.theme.color)
        trackFill.backgroundColor = accentColor
        energyLayer.fillColor = accentColor.withAlphaComponent(0.38).cgColor
        energyLayer.strokeColor = accentColor.withAlphaComponent(0.85).cgColor
        energyLayer.lineWidth = 1.25
        energyLayer.isHidden = !settings.highEnergyBar

        danmakuRow1.isHidden = !settings.danmaku
        danmakuRow2.isHidden = !settings.danmaku
        aiChip.isHidden = !settings.aiVideoSummary
        sponsorChip.isHidden = !settings.sponsorBlock
        pipChip.isHidden = !(settings.backgroundAudio && settings.pictureInPicture)

        let wifiDesc = PlayerViewModel.qualityMap[settings.wifiQuality] ?? "\(settings.wifiQuality)"
        qualityChip.text = "  \(wifiDesc)  "
        accessibilityValue = wifiDesc
        setNeedsLayout()
    }

    private func updateEnergyCurve() {
        let w = trackBg.bounds.width
        guard w > 10 else { return }
        let baseY = trackBg.frame.minY - 2
        let leftX = trackBg.frame.minX
        let maxH: CGFloat = 20
        let samples: [CGFloat] = [0.15, 0.35, 0.25, 0.85, 0.95, 0.45, 0.30, 0.72, 0.40, 0.20]
        let path = UIBezierPath()
        path.move(to: CGPoint(x: leftX, y: baseY))
        let stepX = w / CGFloat(samples.count - 1)
        for (i, amp) in samples.enumerated() {
            let x = leftX + CGFloat(i) * stepX
            let y = baseY - amp * maxH
            if i == 0 {
                path.addLine(to: CGPoint(x: x, y: y))
            } else {
                let prevX = leftX + CGFloat(i - 1) * stepX
                let midX = (prevX + x) / 2
                let prevY = baseY - samples[i - 1] * maxH
                path.addCurve(to: CGPoint(x: x, y: y),
                              controlPoint1: CGPoint(x: midX, y: prevY),
                              controlPoint2: CGPoint(x: midX, y: y))
            }
        }
        path.addLine(to: CGPoint(x: leftX + w, y: baseY))
        path.close()
        energyLayer.path = path.cgPath
    }
}
