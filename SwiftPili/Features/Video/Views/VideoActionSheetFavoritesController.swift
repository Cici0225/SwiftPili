import UIKit

@MainActor
final class VideoActionSheetFavoritesController: UITableViewController {
    let model: VideoActionSheetFolders
    private let editor = PageNavigationSheet()
    private var onConfirm: ((Set<Int>) -> Void)?
    private var onCancel: (() -> Void)?
    private var finished = false

    init(model: VideoActionSheetFolders) {
        self.model = model
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Add to Favorites")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.finish(confirm: false)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.finish(confirm: true)
        })
        tableView.separatorStyle = .none
        tableView.estimatedRowHeight = 66
        tableView.register(VideoActionSheetFolderCell.self, forCellReuseIdentifier: "folder")
        model.refreshMetadataIfNeeded { [weak self] in self?.tableView.reloadData() }
    }

    func update(reload: VideoActionSheetFolders.Reload?, onConfirm: @escaping (Set<Int>) -> Void,
                dismiss: @escaping () -> Void) {
        guard !finished else { return }
        model.reload = reload
        self.onConfirm = onConfirm
        onCancel = dismiss
    }

    func tearDown() {
        finished = true
        editor.dismiss(animated: false)
        model.tearDown()
        onConfirm = nil
        onCancel = nil
    }

    private func finish(confirm: Bool) {
        guard !finished, editor.root == nil, !model.isCreating else { return }
        let callback = confirm && model.isCurrent ? onConfirm : nil
        let dismiss = onCancel
        tearDown()
        callback?(model.selection)
        dismiss?()
    }

    private func showEditor() {
        guard model.isCurrent, editor.root == nil else { return }
        let page = VideoActionSheetCreateController(model: model) { [weak self] created in
            guard let self else { return }
            if created {
                tableView.reloadData()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            editor.dismiss()
        }
        if editor.present(page, from: self, detents: [.medium()], cleanup: { page.tearDown() }) {
            page.navigationController?.view.tintColor = navigationController?.view.tintColor
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : max(1, model.folders.count)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let cell = UITableViewCell()
            var content = UIListContentConfiguration.cell()
            content.text = String(localized: "New Folder…")
            content.textProperties.color = .biliAccent
            content.textProperties.font = UIKitFeedFont.systemFont(textStyle: .body, weight: .medium, traitCollection: traitCollection)
            content.image = UIImage(systemName: "plus.circle.fill")
            content.imageProperties.preferredSymbolConfiguration = .init(textStyle: .title3)
            content.imageProperties.tintColor = .biliAccent
            content.imageToTextPadding = 12
            cell.contentConfiguration = content
            cell.accessibilityTraits = .button
            return cell
        }
        if model.folders.isEmpty {
            let cell = UITableViewCell()
            var content = UIContentUnavailableConfiguration.empty()
            content.text = String(localized: "No Folders")
            content.secondaryText = String(localized: "Could not load your favorite folders. Check the log for details.")
            content.image = UIImage(systemName: "folder.badge.questionmark")
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
            cell.selectionStyle = .none
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "folder", for: indexPath)
        let folder = model.folders[indexPath.row]
        (cell as? VideoActionSheetFolderCell)?.configure(folder, meta: model.metadata[folder.id],
                                                       selected: model.selection.contains(folder.id))
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard model.isCurrent, !model.isCreating, editor.root == nil else { return nil }
        return indexPath.section == 0 || !model.folders.isEmpty ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard model.isCurrent, !model.isCreating, editor.root == nil else { return }
        if indexPath.section == 0 { showEditor(); return }
        guard model.folders.indices.contains(indexPath.row) else { return }
        model.toggle(model.folders[indexPath.row].id)
        tableView.reconfigureRows(at: [indexPath])
    }
}

@MainActor
final class VideoActionSheetFolderCell: UITableViewCell {
    private let icon = UIKitFolderIconView(size: 36)
    private let heading = FavoriteFolderHeading(frame: .zero)
    private let check = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        isAccessibilityElement = true
        check.preferredSymbolConfiguration = .init(textStyle: .title3)
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, heading, check])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ folder: FavFolderListResult.FavFolder, meta: FavoriteFolderResult.FavoriteFolder?, selected: Bool) {
        icon.refreshAccent()
        heading.configure(title: folder.title, count: folder.mediaCount ?? meta?.mediaCount,
                          isPrivate: meta?.isPrivate == true,
                          kind: meta?.isDefault == true ? String(localized: "Default") : nil)
        check.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.tintColor = selected ? .biliAccent : .secondaryLabel
        accessibilityLabel = heading.accessibilityLabel
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
}
