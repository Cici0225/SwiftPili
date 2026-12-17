import UIKit

enum LocalFilterPageRoute: Hashable {
    case settings, ups, videos, title, comment, cloud

    var title: String {
        switch self {
        case .settings: String(localized: "Local Content Filter")
        case .ups: String(localized: "Blocked UPs")
        case .videos: String(localized: "Blocked Videos")
        case .title: String(localized: "Title Keywords")
        case .comment: String(localized: "Comment Keywords")
        case .cloud: String(localized: "Bilibili Cloud Filters")
        }
    }
}

@MainActor
class LocalFilterPageController: UITableViewController {
    let store: LocalContentFilterStore
    let undoCenter: ContentFilterUndoToastCenter
    private(set) var retired = false
    weak var alert: UIAlertController?

    init(store: LocalContentFilterStore = .shared, undoCenter: ContentFilterUndoToastCenter = .shared) {
        self.store = store
        self.undoCenter = undoCenter
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.tintColor = .biliAccent
        tableView.alwaysBounceVertical = true
        store.addObserver(self) { page in
            guard !page.retired else { return }
            page.reloadRules()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !retired else { return }
        tableView.tintColor = .biliAccent
        reloadRules()
    }

    func reloadRules() { tableView.reloadData() }

    func tearDown() {
        retired = true
        alert?.dismiss(animated: false)
    }

    func showFeedback(_ config: UIContentUnavailableConfiguration?) {
        tableView.tableHeaderView = config.map { UIContentUnavailableView(configuration: $0) }
        sizeFeedback()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizeFeedback()
    }

    private func sizeFeedback() {
        guard let header = tableView.tableHeaderView else { return }
        let viewport = tableView.bounds.inset(by: tableView.adjustedContentInset)
        guard viewport.width > 0 else { return }
        let fit = header.systemLayoutSizeFitting(CGSize(width: viewport.width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        let height = max(viewport.height, ceil(fit.height))
        guard abs(header.frame.height - height) > 0.5 else { return }
        header.frame.size.height = height
        tableView.tableHeaderView = header
    }

    func valueCell(_ text: String, symbol: String? = nil, value: String? = nil,
                   destructive: Bool = false, enabled: Bool = true) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        var config = UIListContentConfiguration.valueCell()
        config.text = text
        config.textProperties.numberOfLines = 0
        config.textProperties.color = destructive ? .systemRed : .label
        config.image = symbol.flatMap { UIImage(systemName: $0) }
        config.imageProperties.tintColor = destructive ? .systemRed : .secondaryLabel
        config.secondaryText = value
        config.secondaryTextProperties.font = .monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        cell.contentConfiguration = config
        cell.backgroundColor = .secondarySystemGroupedBackground
        cell.contentView.alpha = enabled ? 1 : 0.5
        cell.isUserInteractionEnabled = enabled
        return cell
    }

    func toggle(_ title: String, value: Bool, change: @escaping (Bool) -> Void) -> UISwitch {
        let control = UISwitch()
        control.isOn = value
        control.onTintColor = .biliAccent
        control.accessibilityLabel = title
        control.addAction(UIAction { [weak self, weak control] _ in
            guard self?.retired == false, let control else { return }
            change(control.isOn)
        }, for: .valueChanged)
        return control
    }

    func offerUndo(_ backup: LocalContentFilterBackup, message: String, symbol: String) {
        // Merge only the removed entries. Never undo intervening settings changes or additions.
        undoCenter.show(message: message, systemImage: symbol) { [store] in
            store.applyBackup(backup, merge: true)
        }
    }

    func showImportCount(_ count: Int, empty: String) {
        let text = count > 0 ? String(format: String(localized: "Imported %lld local filter rules"), count) : empty
        AppNoticeCenter.shared.show(text, style: .success)
    }
}
