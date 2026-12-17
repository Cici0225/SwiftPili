import Observation
import UIKit

@MainActor
final class VideoEnhancementSettingsPageController: PlayerSettingsFormController {
    private let experiments = ExperimentalSettingsStore.shared
    private let capabilities: VideoEnhancementCapabilities
    private var supportRows: [PlayerFormRow] = []
    private var retired = false
    var access: ExperimentalAccessReceipt? {
        didSet {
            if access != oldValue, isViewLoaded, !retired { refresh() }
        }
    }

    init(access: ExperimentalAccessReceipt? = nil, capabilities: VideoEnhancementCapabilities = .current) {
        self.access = access
        self.capabilities = capabilities
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Video Enhancement")
        tableView.cellLayoutMarginsFollowReadableWidth = true
        observeDefaults()
    }

    private var canMutate: Bool {
        guard !retired, experiments.storageError == nil else { return false }
        guard let access else { return experiments.isAllowed(.videoEnhancement) }
        return access.feature == .videoEnhancement && experiments.isCurrentAccess(access)
    }

    private func observeDefaults() {
        guard !retired else { return }
        withObservationTracking {
            _ = canMutate
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDefaults() }
        }
    }

    private func refresh() {
        tableView.tintColor = .biliAccent
        let sections = PlayerFormSection.enhancement(player: nil, capabilities: capabilities)
        supportRows = sections.last?.rows ?? []
        configure(sections, overlay: false) { [weak self] in self?.canMutate == true }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        // The defaults form ends with read-only device badges rather than editable player controls.
        guard path.section == numberOfSections(in: tableView) - 1, supportRows.indices.contains(path.row),
              case .text(let value, _) = supportRows[path.row].control else {
            return super.tableView(tableView, cellForRowAt: path)
        }
        let row = supportRows[path.row]
        let status = path.row == 0 ? capabilities.metalFXSpatial : capabilities.frameInterpolation
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        var content = UIListContentConfiguration.valueCell()
        content.text = row.title
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        let badge = NSMutableAttributedString(string: "")
        if let symbol = row.symbol, let image = UIImage(systemName: symbol) {
            let attachment = NSTextAttachment()
            attachment.image = image.withTintColor(status.isSupported ? .systemGreen : .secondaryLabel,
                                                   renderingMode: .alwaysOriginal)
            badge.append(NSAttributedString(attachment: attachment))
            badge.append(NSAttributedString(string: " "))
        }
        badge.append(NSAttributedString(string: value ?? ""))
        content.secondaryAttributedText = badge
        cell.contentConfiguration = content
        cell.accessibilityLabel = row.title
        cell.accessibilityValue = value
        return cell
    }

    override func detach() {
        retired = true
        supportRows = []
        super.detach()
    }
}
