import UIKit

@MainActor
enum OfflinePlayerPageContent {
    case playback(OfflinePlayerLayout, OfflineMetadata)
    case unavailable(OfflinePlayerPageState.Unavailable, PlayerPageNavigationActions)
}

@MainActor
final class OfflinePlayerPageController: UIViewController {
    private let panel = UIView()
    private let message = UIContentUnavailableView(configuration: UIContentUnavailableConfiguration.empty())
    private let navigation = PlayerChromeButtonRow(frame: .zero)
    private var metadata: OfflineMetadataController?
    private var layout: OfflinePlayerLayout?
    private var unavailable: OfflinePlayerPageState.Unavailable?
    private var onBack: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        message.tintColor = .biliAccent
        for child in [panel, message, navigation] {
            child.isHidden = true
            view.addSubview(child)
        }
    }

    func update(_ content: OfflinePlayerPageContent, reduceTransparency: Bool,
                animate: @MainActor (@escaping @MainActor () -> Void) -> Void = { $0() }) {
        loadViewIfNeeded()
        switch content {
        case .playback(let next, var data):
            if unavailable != nil { clearUnavailable() }
            layout = next
            panel.isHidden = false
            panel.isUserInteractionEnabled = !next.isImmersive
            panel.accessibilityElementsHidden = next.isImmersive
            panel.layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor
            let fill = reduceTransparency ? UIColor(white: 0.11, alpha: 1) : UIColor.white.withAlphaComponent(0.075)
            data.isSplit = next.isSplit
            let child = installMetadataIfNeeded()
            animate { [self] in
                panel.alpha = next.isImmersive ? 0 : 1
                panel.layer.cornerRadius = next.isSplit ? DetailStageLayout.panelCornerRadius : 0
                panel.layer.borderWidth = next.isSplit ? AppStroke.hairlineWidth : 0
                panel.backgroundColor = next.isSplit ? fill : .clear
                layoutPanel(next)
            }
            child.update(data)
        case .unavailable(let reason, let actions):
            removeMetadata()
            onBack = actions.onBack
            navigation.configure(leading: PlayerPageNavigationButtons.items(actions), trailing: [],
                                 spacing: PlayerPageNavigationButtons.spacing)
            if unavailable != reason {
                unavailable = reason
                showUnavailable(reason)
            }
        }
        view.setNeedsLayout()
    }

    private func installMetadataIfNeeded() -> OfflineMetadataController {
        if let metadata { return metadata }
        let child = OfflineMetadataController()
        addChild(child)
        panel.addSubview(child.view)
        child.didMove(toParent: self)
        metadata = child
        return child
    }

    private func removeMetadata() {
        layout = nil
        panel.isHidden = true
        guard let metadata else { return }
        metadata.willMove(toParent: nil)
        metadata.tearDown()
        metadata.view.removeFromSuperview()
        metadata.removeFromParent()
        self.metadata = nil
    }

    private func showUnavailable(_ reason: OfflinePlayerPageState.Unavailable) {
        var config = UIContentUnavailableConfiguration.empty()
        config.background = .clear()
        config.image = UIImage(systemName: "questionmark.folder")
        config.text = reason == .missing ? String(localized: "Not Available") : String(localized: "Download unavailable")
        config.secondaryText = String(localized: "Downloaded files are missing or corrupt.")
        config.button = .filled()
        config.button.title = String(localized: "Back")
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.onBack?() }
        message.configuration = config
        message.isHidden = false
        navigation.isHidden = false
    }

    private func clearUnavailable() {
        unavailable = nil
        onBack = nil
        navigation.reset()
        navigation.isHidden = true
        message.isHidden = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let layout {
            layoutPanel(layout)
        } else if unavailable != nil {
            let bounds = view.bounds
            let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let inset = PlayerPageNavigationButtons.inlineHorizontalPadding
            let width = min(PlayerPageNavigationButtons.slotWidth, max(0, bounds.width - 2 * inset))
            navigation.frame = CGRect(x: rtl ? bounds.maxX - inset - width : bounds.minX + inset,
                                      y: bounds.minY + view.safeAreaInsets.top + PlayerPageNavigationButtons.topPadding,
                                      width: width, height: PlayerPageNavigationButtons.buttonSize)
            message.frame = CGRect(x: bounds.minX, y: navigation.frame.maxY, width: bounds.width,
                                   height: max(0, bounds.maxY - navigation.frame.maxY))
        }
    }

    private func layoutPanel(_ layout: OfflinePlayerLayout) {
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        panel.frame = layout.metadataFrame(in: view.bounds, rightToLeft: rtl)
        metadata?.view.frame = panel.bounds
    }

    func tearDown() {
        removeMetadata()
        clearUnavailable()
    }
}
