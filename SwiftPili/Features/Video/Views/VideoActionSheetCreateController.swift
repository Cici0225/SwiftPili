import UIKit

@MainActor
final class VideoActionSheetCreateController: UITableViewController {
    private let model: VideoActionSheetFolders
    private var completion: ((Bool) -> Void)?
    private let createItem = UIBarButtonItem()
    let titleField = UITextField()
    let privacy = UISwitch()
    private(set) var saveTask: Task<Void, Never>?

    init(model: VideoActionSheetFolders, completion: @escaping (Bool) -> Void) {
        self.model = model
        self.completion = completion
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "New Folder")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            guard let self, saveTask == nil else { return }
            finish(false)
        })
        createItem.primaryAction = UIAction(title: String(localized: "Create")) { [weak self] _ in self?.submit() }
        createItem.style = .done
        titleField.placeholder = String(localized: "Folder Title")
        titleField.font = .preferredFont(forTextStyle: .body)
        titleField.adjustsFontForContentSizeCategory = true
        titleField.addAction(UIAction { [weak self] _ in self?.updateControls() }, for: .editingChanged)
        privacy.accessibilityLabel = String(localized: "Private Folder")
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = false
        updateControls()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 2 }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        if indexPath.row == 0 {
            titleField.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(titleField)
            let margins = cell.contentView.layoutMarginsGuide
            NSLayoutConstraint.activate([
                titleField.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
                titleField.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
                titleField.topAnchor.constraint(equalTo: margins.topAnchor),
                titleField.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            ])
        } else {
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Private Folder")
            cell.contentConfiguration = content
            cell.accessoryView = privacy
        }
        return cell
    }

    private var trimmed: String { (titleField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func updateControls() {
        let busy = saveTask != nil
        navigationController?.isModalInPresentation = busy
        navigationItem.leftBarButtonItem?.isEnabled = !busy
        titleField.isEnabled = !busy
        privacy.isEnabled = !busy
        createItem.isEnabled = !busy && !trimmed.isEmpty && model.isCurrent
        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            navigationItem.rightBarButtonItem = createItem
        }
    }

    private func submit() {
        guard completion != nil, saveTask == nil, model.isCurrent, !trimmed.isEmpty else { return }
        saveTask = Task { [weak self, model, name = trimmed, isPrivate = privacy.isOn] in
            do {
                try await model.createAndSelect(title: name, isPrivate: isPrivate)
                guard !Task.isCancelled, let self else { return }
                saveTask = nil
                finish(model.isCurrent)
            } catch {
                guard !Task.isCancelled, let self else { return }
                saveTask = nil
                updateControls()
                guard model.isCurrent else { finish(false); return }
                guard !BiliAPIRetryPolicy.isCancellation(error) else { return }
                let alert = UIAlertController(title: String(localized: "Operation Failed"),
                                              message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                present(alert, animated: true)
            }
        }
        updateControls()
    }

    private func finish(_ created: Bool) {
        let callback = completion
        completion = nil
        callback?(created)
    }

    func tearDown() {
        completion = nil
        saveTask?.cancel()
        saveTask = nil
    }
}
