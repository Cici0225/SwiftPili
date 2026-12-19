import Observation
import UIKit

@MainActor
final class SetupWizardPageController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private(set) var state = SetupWizardPageState()
    let settings: any SetupWizardSettings
    var onDismiss: (() -> Void)?

    private let progress = UIStackView()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let back = UIButton(configuration: .gray())
    private let nextButton = UIButton(configuration: .filled())
    private lazy var footer = UIStackView(arrangedSubviews: [back, nextButton])
    private var formWidth: NSLayoutConstraint!
    private var formCenter: NSLayoutConstraint!
    private let companionView = UIView()
    private let companionIcon = UIImageView()
    private let companionTitle = UILabel()
    private let companionSubtitle = UILabel()
    private let companionHomePreview = SetupWizardHomePreviewCard()
    private let companionPlayerPreview = SetupWizardPlayerPreviewCard()
    private let companionSteps = UIStackView()
    private var companionLeading: NSLayoutConstraint!
    private var companionWidth: NSLayoutConstraint!
    private weak var inlineHomePreview: SetupWizardHomePreviewCard?
    private weak var inlinePlayerPreview: SetupWizardPlayerPreviewCard?
    private var login: LoginPageController?
    private var tornDown = false
    var canEdit: Bool { !tornDown && !state.isFinished && login == nil }
    var refreshToggles: [() -> Void] = []

    init(settings: any SetupWizardSettings = SetupWizardPreferences()) {
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.trackDivisionLayout()
        title = String(localized: "Setup Wizard")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Skip"), style: .plain, target: self, action: #selector(skip)
        )
        navigationItem.rightBarButtonItem?.tintColor = .label
        view.backgroundColor = .systemGroupedBackground
        progress.spacing = 8
        progress.distribution = .fillEqually
        for _ in SetupWizardStep.allCases {
            let segment = UIView()
            segment.layer.cornerRadius = 2.5
            progress.addArrangedSubview(segment)
        }

        back.configuration?.title = String(localized: "Back")
        back.configuration?.baseForegroundColor = .label
        back.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(advance), for: .touchUpInside)
        nextButton.configuration?.imagePlacement = .trailing
        nextButton.configuration?.imagePadding = 6
        nextButton.configuration?.baseForegroundColor = .white
        nextButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        back.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        footer.spacing = 12
        for button in [back, nextButton] {
            button.configuration?.cornerStyle = .capsule
            button.configuration?.contentInsets = .init(top: 13, leading: 20, bottom: 13, trailing: 20)
            button.configuration?.titleLineBreakMode = .byWordWrapping
            button.configuration?.titleAlignment = .center
            let minimum = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimum.priority = .defaultHigh
            minimum.isActive = true
        }

        for item in [progress, scroll, footer] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        scroll.contentInsetAdjustmentBehavior = .never
        content.axis = .vertical
        content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        let safe = view.safeAreaLayoutGuide
        let frame = scroll.frameLayoutGuide
        let guide = scroll.contentLayoutGuide
        let fullWidth = scroll.widthAnchor.constraint(equalTo: safe.widthAnchor)
        fullWidth.priority = .init(999)
        formWidth = scroll.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.form)
        formCenter = scroll.centerXAnchor.constraint(equalTo: safe.centerXAnchor)
        NSLayoutConstraint.activate([
            fullWidth, formWidth,
            scroll.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            formCenter,
            progress.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            progress.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 20),
            progress.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -20),
            progress.heightAnchor.constraint(equalToConstant: 5),
            scroll.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14),
            footer.leadingAnchor.constraint(equalTo: progress.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: progress.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            content.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -20),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -40),
            content.topAnchor.constraint(equalTo: guide.topAnchor),
            content.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -28),
        ])
        setupCompanionPane(in: safe)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (page: SetupWizardPageController, _: UITraitCollection) in page.render()
        }
        observeSettings()
    }

    private func setupCompanionPane(in safe: UILayoutGuide) {
        companionView.translatesAutoresizingMaskIntoConstraints = false
        companionView.isHidden = true
        view.addSubview(companionView)

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = AppRadius.panel
        card.layer.cornerCurve = .continuous
        companionView.addSubview(card)

        companionIcon.contentMode = .scaleAspectFit
        companionIcon.preferredSymbolConfiguration = .init(pointSize: 42, weight: .semibold)
        companionTitle.font = .preferredFont(forTextStyle: .title2)
        companionTitle.adjustsFontForContentSizeCategory = true
        companionTitle.textAlignment = .center
        companionTitle.numberOfLines = 0
        companionSubtitle.font = .preferredFont(forTextStyle: .subheadline)
        companionSubtitle.adjustsFontForContentSizeCategory = true
        companionSubtitle.textColor = .secondaryLabel
        companionSubtitle.textAlignment = .center
        companionSubtitle.numberOfLines = 0
        companionHomePreview.isHidden = true
        companionPlayerPreview.isHidden = true
        companionSteps.axis = .vertical
        companionSteps.spacing = 10
        companionSteps.alignment = .fill

        let stack = UIStackView(arrangedSubviews: [
            companionIcon, companionHomePreview, companionPlayerPreview,
            companionTitle, companionSubtitle, companionSteps,
        ])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(20, after: companionSubtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        companionLeading = companionView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        companionWidth = companionView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            companionLeading,
            companionWidth,
            companionView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            companionView.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            card.centerYAnchor.constraint(equalTo: companionView.centerYAnchor),
            card.leadingAnchor.constraint(equalTo: companionView.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: companionView.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            companionHomePreview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            companionPlayerPreview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            companionSteps.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    static func formFrame(safe: CGRect, division: CGRect?, rtl: Bool) -> CGRect {
        guard let division, division.midX > safe.minX, division.midX < safe.maxX else { return safe }
        let left = safe.divided(atDistance: max(0, division.minX - safe.minX), from: .minXEdge).slice
        let right = safe.divided(atDistance: max(0, safe.maxX - division.maxX), from: .maxXEdge).slice
        let preferred = rtl ? right : left
        if preferred.width >= 320 { return preferred }
        return max(left.width, right.width) >= 320 ? (rtl ? left : right) : safe
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        guard safe.width > 0 else { return }
        let division = view.activeVerticalDivision
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let form = Self.formFrame(safe: safe, division: division, rtl: rtl)
        let width = min(ReadableWidth.form, form.width)
        let offset = form.midX - safe.midX
        if formWidth.constant != width { formWidth.constant = width }
        if formCenter.constant != offset { formCenter.constant = offset }
        if let division, form != safe {
            let other = form.minX <= division.minX
                ? CGRect(x: division.maxX, y: safe.minY, width: safe.maxX - division.maxX, height: safe.height)
                : CGRect(x: safe.minX, y: safe.minY, width: division.minX - safe.minX, height: safe.height)
            if other.width >= 280 {
                companionView.isHidden = false
                companionLeading.constant = other.minX
                companionWidth.constant = other.width
            } else {
                companionView.isHidden = true
            }
        } else {
            companionView.isHidden = true
        }
        let vertical = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || form.width < 340
        let axis: NSLayoutConstraint.Axis = vertical ? .vertical : .horizontal
        if footer.axis != axis { footer.axis = axis }
    }

    private func observeSettings() {
        guard !tornDown, !state.isFinished else { return }
        withObservationTracking {
            _ = settings.ambient
            _ = settings.canEditFilter
            _ = settings.commentFilter
            _ = settings.verifyPostedComments
            _ = settings.prewarmDecoder
            _ = settings.sponsorBlock
            _ = settings.isLoggedIn
            _ = UIColor.biliAccent
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSettings() }
        }
        render()
    }

    @objc private func goBack() { transition { $0.back() } }
    @objc private func advance() { transition { $0.advance() } }
    @objc func skip() { transition { $0.finish() } }

    private func transition(_ change: (inout SetupWizardPageState) -> Void) {
        guard canEdit else { return }
        let previous = state.step
        change(&state)
        if state.isFinished {
            settings.complete()
            onDismiss?()
        } else if previous != state.step {
            render()
            scroll.setContentOffset(.zero, animated: false)
            UIAccessibility.post(notification: .screenChanged, argument: content.arrangedSubviews.first)
        }
    }

    func refreshPreviews() {
        inlineHomePreview?.apply(settings)
        companionHomePreview.apply(settings)
        inlinePlayerPreview?.apply(settings)
        companionPlayerPreview.apply(settings)
    }

    func render() {
        guard !tornDown, !state.isFinished else { return }
        let style: UIUserInterfaceStyle = switch settings.appearance {
        case .system: .unspecified
        case .dark: .dark
        case .light: .light
        }
        navigationController?.overrideUserInterfaceStyle = style
        overrideUserInterfaceStyle = style
        view.tintColor = .biliAccent
        let step = state.step
        for (index, segment) in progress.arrangedSubviews.enumerated() {
            segment.backgroundColor = index <= step.rawValue ? .biliAccent : .label.withAlphaComponent(0.14)
        }
        back.isHidden = step == .welcome
        nextButton.configuration?.title = step == .ready ? String(localized: "Get Started") : String(localized: "Next")
        nextButton.configuration?.image = UIImage(systemName: step == .ready ? "checkmark.circle.fill" : "arrow.forward")
        nextButton.configuration?.baseBackgroundColor = .biliAccent

        refreshToggles.removeAll()
        inlineHomePreview = nil
        inlinePlayerPreview = nil
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        content.addArrangedSubview(header(step))
        let cards = switch step {
        case .welcome: welcomeCards()
        case .appearance: appearanceCards()
        case .playback: playbackCards()
        case .networkAndCommunity: networkCards()
        case .ready: readyCards()
        }
        for card in cards { content.addArrangedSubview(card) }
        updateCompanion(step: step)
        refreshPreviews()
    }

    private func updateCompanion(step: SetupWizardStep) {
        let showsHome = step == .appearance
        let showsPlayer = step == .playback
        companionHomePreview.isHidden = !showsHome
        companionPlayerPreview.isHidden = !showsPlayer
        companionIcon.isHidden = showsHome || showsPlayer
        companionIcon.image = UIImage(systemName: step.icon)
        companionIcon.tintColor = .biliAccent
        companionTitle.text = step.title
        companionSubtitle.text = step.subtitle
        companionSteps.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in SetupWizardStep.allCases {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            let dot = UIImageView(image: UIImage(systemName: item.rawValue < step.rawValue
                ? "checkmark.circle.fill"
                : (item == step ? "circle.inset.filled" : "circle")))
            dot.tintColor = item.rawValue <= step.rawValue ? .biliAccent : .tertiaryLabel
            dot.setContentHuggingPriority(.required, for: .horizontal)
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.text = item.title
            label.textColor = item == step ? .label : (item.rawValue < step.rawValue ? .secondaryLabel : .tertiaryLabel)
            row.addArrangedSubview(dot)
            row.addArrangedSubview(label)
            companionSteps.addArrangedSubview(row)
        }
    }

    func showLogin() {
        guard (state.step == .welcome || state.step == .ready),
              canEdit, !settings.isLoggedIn, presentedViewController == nil else { return }
        let page = LoginPageController()
        login = page
        page.title = String(localized: "Login")
        page.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel, target: self, action: #selector(closeLogin)
        )
        page.onLogin = { [weak self] in self?.closeLogin() }
        let navigation = UINavigationController(rootViewController: page)
        navigation.view.backgroundColor = .systemBackground
        navigation.view.tintColor = .biliAccent
        navigation.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        navigation.presentationController?.delegate = self
        present(navigation, animated: true)
    }

    @objc private func closeLogin() {
        guard let navigation = login?.navigationController, !navigation.isBeingDismissed else { return }
        navigation.dismiss(animated: true) { [weak self] in self?.loginDidClose() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === login?.navigationController else { return }
        loginDidClose()
    }

    private func loginDidClose() {
        login?.tearDown()
        login = nil
        render()
    }

    func tearDown() {
        tornDown = true
        refreshToggles.removeAll()
        onDismiss = nil
        login?.tearDown()
        login = nil
    }
}

private extension SetupWizardPageController {
    func welcomeCards() -> [UIView] {
        let highlights: [(String, String, String)] = [
            ("bolt.fill", String(localized: "Native 120Hz Experience"),
             String(localized: "Fluid UIKit feeds, instant transitions, and adaptive layouts across iPhone and iPad.")),
            ("play.rectangle.fill", String(localized: "Pro Playback Tools"),
             String(localized: "High-energy seekbar, danmaku, SponsorBlock, PiP, and AI video summaries.")),
            ("server.rack", String(localized: "Smart Network & Privacy"),
             String(localized: "Smart CDN routing, PCDN blocking, parallel streams, and local comment tools.")),
        ]
        let highlightRows: [UIView] = highlights.map { icon, heading, detail in
            let title = label(heading, .subheadline)
            title.font = .systemFont(ofSize: title.font.pointSize, weight: .semibold)
            let copy = stack([title, label(detail, .footnote, color: .secondaryLabel)], spacing: 2)
            let row = stack([symbol(icon, size: 24), copy], axis: .horizontal, spacing: 12)
            row.alignment = .top
            return row
        }
        return [
            accountCard(),
            card(String(localized: "Highlights"), icon: "sparkles", rows: separated(highlightRows)),
        ]
    }

    func accountCard() -> UIView {
        let account: UIView
        if settings.isLoggedIn {
            account = stack([symbol("checkmark.seal.fill", color: .systemGreen),
                             label(String(localized: "Signed in to Bilibili"), .headline)], axis: .horizontal)
        } else {
            let prompt = String(localized: "Sign in with QR Code, SMS, Password, or Cookie Import to sync your recommendations, favorites, and high-bitrate streams.")
            var config = UIButton.Configuration.filled()
            config.image = UIImage(systemName: "qrcode.viewfinder")
            config.title = String(localized: "Log In")
            config.imagePadding = 6
            config.baseBackgroundColor = .biliAccent
            config.baseForegroundColor = .white
            config.cornerStyle = .capsule
            config.buttonSize = .large
            let button = UIButton(configuration: config)
            button.addAction(UIAction { [weak self] _ in self?.showLogin() }, for: .touchUpInside)
            let group = stack([label(prompt, .subheadline, color: .secondaryLabel), button])
            group.alignment = .leading
            account = group
        }
        return card(String(localized: "Accounts"), icon: "person.crop.circle.fill", rows: [account])
    }

    func appearanceCards() -> [UIView] {
        let preview = SetupWizardHomePreviewCard()
        inlineHomePreview = preview

        let modes = AppearanceMode.allCases.map { mode in
            pill(SettingsHubSummary.appearanceLabel(mode), icon: mode.icon,
                 selected: settings.appearance == mode, vertical: true) { [settings] in
                settings.appearance = mode
            }
        }
        var colors: [UIView] = AccentTheme.allCases.map { theme in
            choice(String(localized: String.LocalizationValue(theme.rawValue)), swatch: UIColor(theme.color),
                   selected: settings.theme == theme) { [settings] in settings.theme = theme }
        }
        if settings.supportsAlternateIcons {
            colors.append(toggle(String(localized: "Sync App Icon"), "app.badge", \.syncAppIcon))
        }
        var cards: [UIView] = [
            preview,
            card(String(localized: "Appearance Mode"), icon: "moon.circle.fill", rows: [columns(modes)]),
            card(String(localized: "Accent Color"), icon: "paintpalette.fill", rows: colors),
            card(String(localized: "Ambient Mode"), icon: "sun.haze.fill", rows: [
                toggle(String(localized: "Ambient Mode"), "sun.haze", \.ambient),
            ]),
            layoutCard(),
        ]
        if settings.supportsPadDetailSplit { cards.append(detailLayoutCard()) }
        return cards
    }

    func layoutTitle(_ mode: HomeLayoutMode) -> String {
        switch mode {
        case .grid: String(localized: "Grid")
        case .list: String(localized: "List")
        }
    }

    func layoutCard() -> UIView {
        let layouts = HomeLayoutMode.allCases.map { mode in
            pill(layoutTitle(mode), icon: mode.icon, selected: settings.layout == mode) { [settings] in
                settings.layout = mode
            }
        }
        let aspects = CoverAspect.allCases.map { aspect in
            pill(aspect.label, icon: aspect.icon, selected: settings.aspect == aspect) { [settings] in
                settings.aspect = aspect
            }
        }
        let displays = CoverDisplayMode.allCases.map { display in
            pill(display.label, icon: display.icon, selected: settings.display == display) { [settings] in
                settings.display = display
            }
        }
        return card(String(localized: "Homepage Layout"), icon: "square.grid.2x2.fill", rows: [
            label(String(localized: "Layout"), .footnote, color: .secondaryLabel), columns(layouts),
            toggle(String(localized: "Show Large First Video Card"), "rectangle.topthird.inset.filled", \.showsHomeHero),
            label(String(localized: "Cover Aspect"), .footnote, color: .secondaryLabel), columns(aspects),
            label(String(localized: "Cover Display"), .footnote, color: .secondaryLabel), columns(displays),
        ])
    }

    func playbackCards() -> [UIView] {
        let preview = SetupWizardPlayerPreviewCard()
        inlinePlayerPreview = preview

        let qualities = PlayerViewModel.selectableQualities
        var wifiTiles: [UIView] = []
        for start in stride(from: 0, to: qualities.count, by: 2) {
            var pair: [UIView] = qualities[start..<min(start + 2, qualities.count)].map { quality in
                choice(quality.desc, subtitle: qualityNote(quality.id),
                       selected: settings.wifiQuality == quality.id) { [settings] in
                    settings.wifiQuality = quality.id
                }
            }
            if pair.count == 1, !traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                pair.append(UIView())
            }
            wifiTiles.append(columns(pair))
        }

        let cellularIDs = [80, 64, 32, 16]
        let cellularChoices = qualities.filter { cellularIDs.contains($0.id) || $0.id == settings.cellularQuality }
        var cellularTiles: [UIView] = []
        for start in stride(from: 0, to: cellularChoices.count, by: 2) {
            var pair: [UIView] = cellularChoices[start..<min(start + 2, cellularChoices.count)].map { quality in
                let button = choice(quality.desc, subtitle: qualityNote(quality.id),
                                    selected: settings.cellularQuality == quality.id) { [settings] in
                    settings.cellularQuality = quality.id
                }
                button.accessibilityIdentifier = "cellular.\(quality.id)"
                return button
            }
            if pair.count == 1, !traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                pair.append(UIView())
            }
            cellularTiles.append(columns(pair))
        }

        let portraitPills = PortraitVideoPresentationMode.allCases.map { mode in
            pill(mode.label,
                 icon: mode == .inlineExpandable ? "rectangle.portrait" : "rectangle.portrait.arrowtriangle.2.outward",
                 selected: settings.portraitVideoMode == mode) { [settings] in
                settings.portraitVideoMode = mode
            }
        }

        let playback = separated([
            toggle(String(localized: "Danmaku"), "bubble.left.and.text.bubble.right", \.danmaku),
            toggle(String(localized: "Background Audio"), "speaker.wave.2", \.backgroundAudio),
            toggle(String(localized: "Picture in Picture"), "pip", \.pictureInPicture, enabledBy: \.backgroundAudio),
            toggle(String(localized: "In-App Mini Player"), "rectangle.inset.bottomright.filled", \.miniPlayer),
            toggle(String(localized: "Enable SponsorBlock"), "shield.lefthalf.filled", \.sponsorBlock),
            toggle(String(localized: "Resume Last Position"), "clock.arrow.circlepath", \.resume),
            toggle(String(localized: "Skip Anime Intro & Outro"), "forward.frame", \.skipAnimeIntroOutro),
            toggle(String(localized: "High-Energy Progress Bar"), "waveform.path.ecg", \.highEnergyBar),
            toggle(String(localized: "AI Video Summary"), "sparkles", \.aiVideoSummary),
        ])
        return [
            preview,
            card(String(localized: "Wi-Fi Quality"), icon: "wifi", rows: wifiTiles),
            card(String(localized: "Cellular Quality"), icon: "antenna.radiowaves.left.and.right", rows: cellularTiles),
            card(String(localized: "Portrait Video Mode"), icon: "rectangle.portrait.arrowtriangle.2.outward",
                 rows: [columns(portraitPills)]),
            card(SetupWizardStep.playback.title, icon: "play.circle.fill", rows: playback),
        ]
    }

    func qualityNote(_ id: Int) -> String {
        switch id {
        case 127, 126, 125, 120, 116, 112: String(localized: "Requires VIP")
        case 80, 74: String(localized: "Requires login")
        case 64, 32, 16: String(localized: "Free")
        default: ""
        }
    }

    func networkCards() -> [UIView] {
        let codecs = VideoCodecPreference.allCases
        var codecRows: [UIView] = []
        for start in stride(from: 0, to: codecs.count, by: 2) {
            let pair: [UIView] = codecs[start..<min(start + 2, codecs.count)].map { codec in
                choice(codec.label, selected: settings.preferredCodec == codec) { [settings] in
                    settings.preferredCodec = codec
                }
            }
            codecRows.append(columns(pair))
        }
        return [
            card(String(localized: "Network & Delivery"), icon: "server.rack", rows: separated([
                toggle(String(localized: "Smart CDN Selection"), "wand.and.stars", \.smartCDN),
                toggle(String(localized: "Block PCDN"), "network.badge.shield.half.filled", \.blockPCDN),
                toggle(String(localized: "Parallel Connections"), "arrow.triangle.branch", \.parallelConnections),
            ])),
            card(String(localized: "Decoding & Engine"), icon: "cpu", rows: [
                toggle(String(localized: "Prewarm Decoder"), "bolt.badge.clock", \.prewarmDecoder),
                label(String(localized: "Preferred Codec"), .footnote, color: .secondaryLabel),
            ] + codecRows),
            card(String(localized: "Browsing & Community"), icon: "bubble.left.and.bubble.right.fill", rows: separated([
                toggle(String(localized: "AI Comment Filter"), "sparkle.magnifyingglass", \.commentFilter,
                       enabledBy: \.canEditFilter),
                toggle(String(localized: "Verify Posted Comments"), "text.badge.checkmark", \.verifyPostedComments,
                       enabledBy: \.canEditFilter),
                toggle(String(localized: "Show Comment Ornaments"), "sparkles", \.showCommentOrnaments),
                toggle(String(localized: "Clipboard Link Detection"), "doc.on.clipboard", \.clipboard),
                toggle(String(localized: "Spotlight Indexing"), "magnifyingglass.circle", \.spotlightIndexing),
            ])),
        ]
    }

    func readyCards() -> [UIView] {
        [
            accountCard(),
            card(String(localized: "Summary"), icon: "checkmark.circle.fill", rows: separated(summaryRows())),
        ]
    }

    func summaryRows() -> [UIView] {
        func status(_ enabled: Bool) -> String { enabled ? String(localized: "On") : String(localized: "Off") }
        let wifiQuality = PlayerViewModel.qualityMap[settings.wifiQuality] ?? String(settings.wifiQuality)
        let cellularQuality = PlayerViewModel.qualityMap[settings.cellularQuality] ?? String(settings.cellularQuality)
        let background = settings.backgroundAudio && settings.pictureInPicture
            ? String(localized: "On (PiP)") : status(settings.backgroundAudio)
        let layout = "\(layoutTitle(settings.layout)) / \(settings.aspect.label) / \(settings.display.label)"
        var items: [(String, String)] = [
            (String(localized: "Appearance Mode"), SettingsHubSummary.appearanceLabel(settings.appearance)),
            (String(localized: "Color"), String(localized: String.LocalizationValue(settings.theme.rawValue))),
            (String(localized: "Ambient Mode"), status(settings.ambient)),
            (String(localized: "Homepage Layout"), layout),
            (String(localized: "Show Large First Video Card"), status(settings.showsHomeHero)),
        ]
        if settings.supportsPadDetailSplit {
            let detail = settings.detailStartsInStage ? String(localized: "Direct Stage") : String(localized: "Hero First")
            items.append((String(localized: "iPad Detail Layout"), detail))
        }
        items += [
            (String(localized: "Wi-Fi Quality"), wifiQuality),
            (String(localized: "Cellular Quality"), cellularQuality),
            (String(localized: "Portrait Video Mode"), settings.portraitVideoMode.label),
            (String(localized: "Danmaku"), status(settings.danmaku)),
            (String(localized: "Background Audio"), background),
            (String(localized: "In-App Mini Player"), status(settings.miniPlayer)),
            (String(localized: "SponsorBlock"), status(settings.sponsorBlock)),
            (String(localized: "Resume Last Position"), status(settings.resume)),
            (String(localized: "Skip Anime Intro & Outro"), status(settings.skipAnimeIntroOutro)),
            (String(localized: "High-Energy Progress Bar"), status(settings.highEnergyBar)),
            (String(localized: "AI Video Summary"), status(settings.aiVideoSummary)),
            (String(localized: "Smart CDN Selection"), status(settings.smartCDN)),
            (String(localized: "Parallel Connections"), status(settings.parallelConnections)),
            (String(localized: "Preferred Codec"), settings.preferredCodec.label),
            (String(localized: "AI Comment Filter"), status(settings.commentFilter)),
            (String(localized: "Verify Posted Comments"), status(settings.verifyPostedComments)),
            (String(localized: "Spotlight Indexing"), status(settings.spotlightIndexing)),
        ]
        return items.map { title, value in
            let name = label(title, .footnote, color: .secondaryLabel)
            let detail = label(value)
            let vertical = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            if !vertical { detail.textAlignment = .right }
            let row = stack([name, detail], axis: vertical ? .vertical : .horizontal, spacing: vertical ? 3 : 12)
            row.isAccessibilityElement = true
            row.accessibilityLabel = title
            row.accessibilityValue = value
            return row
        }
    }
}
