import Observation
import UIKit

@MainActor
private final class FolderFormNavigation: UINavigationController, UINavigationControllerDelegate {
    func configure(for root: UIViewController) {
        modalPresentationStyle = .formSheet
        delegate = self
        preferredContentSize = size(for: root)
    }

    private func size(for page: UIViewController) -> CGSize {
        switch page {
        case is FavoriteFolderEditorController: CGSize(width: 540, height: 360)
        case is FavoriteSmartBatchController, is FavoriteSmartBatchPreviewController: CGSize(width: 640, height: 700)
        default: CGSize(width: 540, height: 600)
        }
    }

    func navigationController(_ navigationController: UINavigationController,
                              willShow viewController: UIViewController, animated: Bool) {
        preferredContentSize = size(for: viewController)
    }
}

extension UIViewController {
    func presentFolderSheet(_ content: UIViewController) {
        guard presentedViewController == nil else { return }
        // Editors and previews share the presenting form, even when its own width is compact.
        if let form = navigationController as? FolderFormNavigation {
            guard form.topViewController === self, form.transitionCoordinator == nil else { return }
            form.pushViewController(content, animated: true)
            return
        }
        let navigation: UINavigationController
        if traitCollection.userInterfaceIdiom == .pad, traitCollection.horizontalSizeClass == .regular {
            let form = FolderFormNavigation(rootViewController: content)
            form.configure(for: content)
            navigation = form
        } else {
            navigation = UINavigationController(rootViewController: content)
            navigation.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
            navigation.sheetPresentationController?.detents = [.medium(), .large()]
            navigation.sheetPresentationController?.prefersGrabberVisible = true
        }
        navigation.view.tintColor = .biliAccent
        present(navigation, animated: true)
    }

    func finishFolderPage(completion: (() -> Void)? = nil) {
        guard let form = navigationController as? FolderFormNavigation, form.viewControllers.first !== self else {
            dismiss(animated: true, completion: completion)
            return
        }
        guard form.topViewController === self, form.popViewController(animated: true) === self else { return }
        guard let completion else { return }
        if let transition = form.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { context in
               if !context.isCancelled { completion() }
           }) { return }
        completion()
    }

    fileprivate func presentFolderError(_ error: Error) {
        let alert = UIAlertController(
            title: String(localized: "Operation Failed"), message: error.localizedDescription, preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

@MainActor
final class FavoriteFolderPickerController: UITableViewController {
    typealias Folder = FavoriteFolderResult.FavoriteFolder
    struct Destination {
        let sourceID: Int
        let create: @MainActor (String, String, Bool) async throws -> Folder
    }

    private let destination: Destination?
    private var showsCreateRow = false
    private let isCurrent: () -> Bool
    private let load: @MainActor () async throws -> [Folder]
    private let save: @MainActor (Int) async throws -> Void
    private let onSaved: () -> Void
    private var folders: [Folder] = []
    private(set) var work: Task<Void, Never>?

    init(
        title: String = String(localized: "Add to Favorites"),
        destination: Destination? = nil,
        isCurrent: @escaping () -> Bool,
        load: @escaping @MainActor () async throws -> [Folder],
        save: @escaping @MainActor (Int) async throws -> Void,
        onSaved: @escaping () -> Void = {}
    ) {
        self.destination = destination
        self.isCurrent = isCurrent
        self.load = load
        self.save = save
        self.onSaved = onSaved
        super.init(style: .insetGrouped)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.work?.cancel()
            self?.dismiss(animated: true)
        })
        tableView.separatorStyle = .none
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "folder")
        observeAccount()
        loadFolders()
    }

    private func observeAccount() {
        let current = withObservationTracking {
            isCurrent()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAccount() }
        }
        if !current {
            work?.cancel()
            navigationController?.presentingViewController?.dismiss(animated: true)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        work?.cancel()
    }

    private func loadFolders() {
        guard work == nil, isCurrent() else { return }
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        work = Task { [weak self, load, isCurrent] in
            defer { self?.work = nil }
            guard !Task.isCancelled, isCurrent() else { return }
            do {
                let result = try await load()
                guard let self, !Task.isCancelled, isCurrent() else { return }
                folders = result.filter { $0.id > 0 && $0.id != destination?.sourceID }
                showsCreateRow = destination != nil
                tableView.reloadData()
                if folders.isEmpty && !showsCreateRow {
                    var empty = UIContentUnavailableConfiguration.empty()
                    empty.text = String(localized: "No Folders")
                    empty.image = UIImage(systemName: "folder")
                    contentUnavailableConfiguration = empty
                } else {
                    contentUnavailableConfiguration = nil
                }
            } catch {
                guard let self, !Task.isCancelled, isCurrent(), !BiliAPIRetryPolicy.isCancellation(error) else { return }
                contentUnavailableConfiguration = LibraryPageState.failure(error.localizedDescription)
                    .configuration(traits: traitCollection) { [weak self] in self?.loadFolders() }
            }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { showsCreateRow ? 2 : 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        showsCreateRow && section == 0 ? 1 : folders.count
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard showsCreateRow, section == 0, folders.isEmpty else { return nil }
        return String(localized: "No other folders yet. Create one above.")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if showsCreateRow, indexPath.section == 0 {
            let cell = UITableViewCell()
            var content = UIListContentConfiguration.subtitleCell()
            content.text = String(localized: "New Destination Folder")
            content.secondaryText = String(localized: "Supports setting as private folder")
            content.secondaryTextProperties.color = .secondaryLabel
            content.textProperties.color = .biliAccent
            content.image = UIImage(systemName: "folder.badge.plus")
            content.imageProperties.tintColor = .biliAccent
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            return cell
        }
        let folder = folders[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "folder", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.textProperties.font = UIKitFeedFont.systemFont(textStyle: .body, weight: .semibold,
                                                              traitCollection: traitCollection)
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.textToSecondaryTextVerticalPadding = 3
        content.imageToTextPadding = 12
        content.image = UIImage(systemName: "folder.fill")
        content.imageProperties.tintColor = .biliAccent
        content.text = folder.title
        content.textProperties.numberOfLines = 0
        content.secondaryText = folder.mediaCount.map { String(localized: "\($0) items") }
        cell.contentConfiguration = content
        cell.accessoryView = folder.isPrivate ? UIImageView(image: UIImage(
            systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1)
        )) : nil
        cell.accessoryView?.tintColor = .secondaryLabel
        cell.accessibilityHint = folder.isPrivate ? String(localized: "Private Folder") : nil
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard work == nil, isCurrent(), presentedViewController == nil else { return }
        if showsCreateRow, indexPath.section == 0, let destination {
            let editor = FavoriteFolderEditorController(
                mode: .create, isCurrent: isCurrent,
                save: { title, intro, privacy in
                    let folder = try await destination.create(title, intro, privacy)
                    guard folder.id > 0, folder.id != destination.sourceID else { throw URLError(.cannotParseResponse) }
                    return folder
                },
                onCreated: { [weak self] folder in self?.useCreatedFolder(folder) }
            )
            presentFolderSheet(editor)
            return
        }
        guard folders.indices.contains(indexPath.row) else { return }
        selectFolder(folders[indexPath.row].id)
    }

    func useCreatedFolder(_ folder: Folder) {
        guard let destination, showsCreateRow, isCurrent(), work == nil,
              folder.id > 0, folder.id != destination.sourceID else { return }
        folders.removeAll { $0.id == folder.id }
        folders.insert(folder, at: 0)
        tableView.reloadData()
        selectFolder(folder.id)
    }

    private func selectFolder(_ id: Int) {
        setSaving(true)
        work = Task { [weak self, save, isCurrent] in
            defer {
                self?.work = nil
                self?.setSaving(false)
            }
            guard !Task.isCancelled, isCurrent() else { return }
            do {
                try await save(id)
                guard let self, !Task.isCancelled, isCurrent() else { return }
                onSaved()
                dismiss(animated: true)
            } catch {
                guard let self, !Task.isCancelled, isCurrent(), !BiliAPIRetryPolicy.isCancellation(error) else { return }
                presentFolderError(error)
            }
        }
    }

    private func setSaving(_ saving: Bool) {
        navigationController?.isModalInPresentation = saving
        navigationItem.leftBarButtonItem?.isEnabled = !saving
        tableView.allowsSelection = !saving
        if saving {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            navigationItem.rightBarButtonItem = nil
        }
    }
}

@MainActor
final class FavoriteFolderEditorController: UITableViewController, UITextViewDelegate {
    typealias Folder = FavoriteFolderResult.FavoriteFolder
    enum Mode {
        case create
        case edit(FavoriteFolderResult.FavoriteFolder)
    }

    private let mode: Mode
    private let isCurrent: () -> Bool
    private let save: @MainActor (String, String, Bool) async throws -> Folder?
    private let onCreated: ((Folder) -> Void)?
    private let fetchIntro: (Int) async throws -> String?
    private(set) var prefillTask: Task<Void, Never>?
    private(set) var saveTask: Task<Void, Never>?
    private enum IntroState { case loading, failed, ready }
    private var introState: IntroState = .ready
    private var didEditIntro = false
    private var isSaving: Bool { saveTask != nil }
    private let titleField = UITextField()
    private let introField = UITextView()
    private let placeholder = UILabel()
    private let privacy = UISwitch()
    private let saveItem = UIBarButtonItem()
    private var introHeight: NSLayoutConstraint?

    convenience init(
        mode: Mode, model: FavoritesViewModel,
        fetchIntro: @escaping (Int) async throws -> String? = FavoriteFolderEditorController.loadIntro
    ) {
        let revision = model.folderAccountRevision
        self.init(mode: mode, isCurrent: { revision == model.folderAccountRevision }, fetchIntro: fetchIntro) {
            name, intro, privacy in
            switch mode {
            case .create:
                try await model.performCreateFolder(title: name, intro: intro, isPrivate: privacy)
            case .edit(let folder):
                try await model.performEditFolder(folder, title: name, intro: intro, isPrivate: privacy)
            }
            return nil
        }
    }

    private static func loadIntro(_ id: Int) async throws -> String? {
        let content = try await UserAPI.getFavoriteContent(mediaId: id, pn: 1, ps: 1)
        guard let info = content.info, info.id == id else { throw URLError(.cannotParseResponse) }
        return info.intro
    }

    init(
        mode: Mode, isCurrent: @escaping () -> Bool,
        fetchIntro: @escaping (Int) async throws -> String? = FavoriteFolderEditorController.loadIntro,
        save: @escaping @MainActor (String, String, Bool) async throws -> Folder?,
        onCreated: ((Folder) -> Void)? = nil
    ) {
        self.mode = mode
        self.isCurrent = isCurrent
        self.save = save
        self.onCreated = onCreated
        self.fetchIntro = fetchIntro
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.finishFolderPage()
        })
        saveItem.primaryAction = UIAction { [weak self] _ in self?.submit() }
        saveItem.style = .done
        navigationItem.rightBarButtonItem = saveItem
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = false
        titleField.placeholder = String(localized: "Folder Title")
        titleField.font = .preferredFont(forTextStyle: .body)
        titleField.adjustsFontForContentSizeCategory = true
        titleField.addAction(UIAction { [weak self] _ in self?.updateSaveButton() }, for: .editingChanged)
        titleField.addAction(UIAction { [weak self] _ in self?.introField.becomeFirstResponder() }, for: .editingDidEndOnExit)
        titleField.returnKeyType = .next
        introField.font = .preferredFont(forTextStyle: .body)
        introField.adjustsFontForContentSizeCategory = true
        introField.delegate = self
        introField.backgroundColor = .clear
        introField.textContainerInset = .zero
        introField.textContainer.lineFragmentPadding = 0
        placeholder.text = String(localized: "Description (optional)")
        placeholder.font = introField.font
        placeholder.textColor = .placeholderText
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.isAccessibilityElement = false
        introField.accessibilityLabel = placeholder.text
        introField.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: introField.frameLayoutGuide.topAnchor),
            placeholder.leadingAnchor.constraint(equalTo: introField.frameLayoutGuide.leadingAnchor),
            placeholder.trailingAnchor.constraint(equalTo: introField.frameLayoutGuide.trailingAnchor),
        ])
        switch mode {
        case .create:
            title = onCreated == nil ? String(localized: "New Folder") : String(localized: "New Destination Folder")
            saveItem.title = onCreated == nil ? String(localized: "Create") : String(localized: "Create & Use")
        case .edit(let folder):
            title = String(localized: "Edit Folder")
            saveItem.title = String(localized: "Save Changes")
            titleField.text = folder.title
            privacy.isOn = folder.isPrivate
            introField.text = folder.intro ?? ""
            if folder.intro == nil { prefillIntro(folder.id) }
        }
        updateSaveButton()
        updateIntroLayout()
        observeAccount()
    }

    private func observeAccount() {
        let current = withObservationTracking {
            isCurrent()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAccount() }
        }
        if !current {
            prefillTask?.cancel()
            saveTask?.cancel()
            // A nested destination editor is dismissed together with its picker.
            if onCreated == nil { navigationController?.presentingViewController?.dismiss(animated: true) }
        }
    }

    private func prefillIntro(_ id: Int) {
        introState = .loading
        placeholder.text = String(localized: "Loading…")
        updateSaveButton()
        prefillTask = Task { [weak self, fetchIntro] in
            do {
                guard let text = try await fetchIntro(id) else { throw URLError(.cannotParseResponse) }
                guard !Task.isCancelled, let self, isCurrent(), !didEditIntro else { return }
                introField.text = text
                introState = .ready
                placeholder.text = introField.accessibilityLabel
                updateIntroLayout()
                updateSaveButton()
            } catch {
                guard !Task.isCancelled, let self, isCurrent(), !didEditIntro else { return }
                introState = .failed
                placeholder.text = String(localized: "Load Failed")
                updateSaveButton()
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        prefillTask?.cancel()
        saveTask?.cancel()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        if case .edit(let folder) = mode, folder.isDefault { return 1 }
        return 2
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 2 : 1
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        if indexPath.section == 1 {
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Private Folder")
            cell.contentConfiguration = content
            cell.accessoryView = privacy
            return cell
        }
        let field: UIView = indexPath.row == 0 ? titleField : introField
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(field)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            field.topAnchor.constraint(equalTo: margins.topAnchor),
            field.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
        if field === introField {
            introHeight?.isActive = false
            let font = introField.font ?? .preferredFont(forTextStyle: .body)
            introHeight = field.heightAnchor.constraint(equalToConstant: ceil(2 * font.lineHeight))
            introHeight?.priority = .defaultHigh
            introHeight?.isActive = true
        }
        return cell
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateIntroLayout()
    }

    func textViewDidChange(_ textView: UITextView) {
        didEditIntro = true
        if introState != .ready {
            prefillTask?.cancel()
            introState = .ready
            placeholder.text = introField.accessibilityLabel
            updateSaveButton()
        }
        updateIntroLayout()
    }

    private func updateIntroLayout() {
        placeholder.isHidden = !introField.text.isEmpty
        guard let introHeight, let font = introField.font, introField.bounds.width > 0 else { return }
        let fit = introField.sizeThatFits(CGSize(width: introField.bounds.width, height: .greatestFiniteMagnitude))
        let height = ceil(min(5 * font.lineHeight, max(2 * font.lineHeight, fit.height)))
        guard height != introHeight.constant else { return }
        introHeight.constant = height
        tableView.performBatchUpdates(nil)
    }

    private var trimmedTitle: String { (titleField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func updateSaveButton() {
        if introState == .failed, case .edit(let folder) = mode {
            navigationItem.rightBarButtonItem = UIBarButtonItem(primaryAction: UIAction(
                title: String(localized: "Retry")
            ) { [weak self] _ in self?.prefillIntro(folder.id) })
        } else if !isSaving {
            navigationItem.rightBarButtonItem = saveItem
        }
        saveItem.isEnabled = !isSaving && introState == .ready && !trimmedTitle.isEmpty
    }

    private func setSaving(_ saving: Bool) {
        navigationController?.isModalInPresentation = saving
        navigationItem.leftBarButtonItem?.isEnabled = !saving
        titleField.isEnabled = !saving
        introField.isEditable = !saving
        privacy.isEnabled = !saving
        updateSaveButton()
        if saving {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        }
    }

    private func submit() {
        let name = trimmedTitle
        guard !isSaving, introState == .ready, !name.isEmpty, isCurrent() else { return }
        let intro = introField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        saveTask = Task { [weak self, save, isCurrent, privacy = privacy.isOn, onCreated] in
            defer { self?.saveTask = nil }
            guard !Task.isCancelled, isCurrent() else { return }
            do {
                let folder = try await save(name, intro, privacy)
                guard let self, !Task.isCancelled, isCurrent() else { return }
                navigationController?.isModalInPresentation = false
                finishFolderPage {
                    if let folder, isCurrent() { onCreated?(folder) }
                }
            } catch {
                guard let self, !Task.isCancelled, isCurrent() else { return }
                saveTask = nil
                setSaving(false)
                if !BiliAPIRetryPolicy.isCancellation(error) { presentFolderError(error) }
            }
        }
        setSaving(true)
    }
}

@MainActor
final class ManageFavoriteFoldersController: UIKitBaseCollectionViewController {
    private let model: FavoritesViewModel
    private let revision: UInt64
    private var dataSource: UICollectionViewDiffableDataSource<Int, Int>?
    private var folders: [FavoriteFolderResult.FavoriteFolder] = []
    private var folderByID: [Int: FavoriteFolderResult.FavoriteFolder] = [:]
    private var isDisabled = false

    init(model: FavoritesViewModel) {
        self.model = model
        revision = model.folderAccountRevision
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var allowsSelectionHighlight: Bool { true }

    override func makeCollectionLayout() -> UICollectionViewLayout {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.backgroundColor = .clear
        config.showsSeparators = false
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, !isDisabled,
                  let id = dataSource?.itemIdentifier(for: indexPath),
                  let folder = folderByID[id],
                  !folder.isDefault else {
                return nil
            }
            let deleteAction = UIContextualAction(
                style: .destructive,
                title: String(localized: "Delete Folder")
            ) { [weak self] _, _, completion in
                self?.onRequestDelete(folder)
                completion(true)
            }
            deleteAction.image = UIImage(systemName: "trash")

            let editAction = UIContextualAction(
                style: .normal,
                title: String(localized: "Edit Folder")
            ) { [weak self] _, _, completion in
                self?.onRequestEdit(folder)
                completion(true)
            }
            editAction.image = UIImage(systemName: "pencil")
            editAction.backgroundColor = .biliAccent

            let swipeConfig = UISwipeActionsConfiguration(actions: [deleteAction, editAction])
            swipeConfig.performsFirstActionWithFullSwipe = false
            return swipeConfig
        }
        return UICollectionViewCompositionalLayout.list(using: config)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Manage Folders")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in
            self?.showEditor(.create)
        })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "New Folder")
        view.backgroundColor = .systemGroupedBackground
        collectionView.dragInteractionEnabled = true
        configureDataSource()
        observeFolders()
    }

    private func observeFolders() {
        let current = withObservationTracking {
            model.folders
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFolders() }
        }
        if !isDisabled { update(current) }
    }

    private func showEditor(_ mode: FavoriteFolderEditorController.Mode) {
        guard !isDisabled, revision == model.folderAccountRevision else { return }
        presentFolderSheet(FavoriteFolderEditorController(mode: mode, model: model))
    }

    private func onRequestEdit(_ folder: FavoriteFolderResult.FavoriteFolder) {
        guard !folder.isDefault else { return }
        showEditor(.edit(folder))
    }

    private func onRequestDelete(_ folder: FavoriteFolderResult.FavoriteFolder) {
        guard !folder.isDefault, !isDisabled else { return }
        let alert = UIAlertController(
            title: String(format: String(localized: "Delete “%@”?"), folder.title),
            message: String(localized: "The folder and its saved list are removed from your account."),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: String(localized: "Delete Folder"), style: .destructive) { [weak self] _ in
            self?.runMutation { try await $0.performDeleteFolder(folder) }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            let cell = dataSource?.indexPath(for: folder.id).flatMap { collectionView.cellForItem(at: $0) }
            popover.sourceView = cell ?? view
            popover.sourceRect = cell?.bounds ?? view.bounds
            if cell == nil { popover.permittedArrowDirections = [] }
        }
        present(alert, animated: true)
    }

    private func runMutation(_ operation: @escaping @MainActor (FavoritesViewModel) async throws -> Void) {
        guard !isDisabled else { return }
        setWorking(true)
        Task {
            defer {
                setWorking(false)
                update(model.folders)
            }
            guard revision == model.folderAccountRevision else { return }
            do {
                try await operation(model)
            } catch {
                guard revision == model.folderAccountRevision, !BiliAPIRetryPolicy.isCancellation(error) else { return }
                presentFolderError(error)
                await model.reload()
            }
        }
    }

    private func setWorking(_ working: Bool) {
        isDisabled = working
        collectionView.isUserInteractionEnabled = !working
        navigationItem.leftBarButtonItem?.isEnabled = !working
        navigationItem.rightBarButtonItem?.isEnabled = !working
        navigationController?.isModalInPresentation = working
    }

    override func shouldSelectItem(at indexPath: IndexPath) -> Bool {
        guard !isDisabled,
              let id = dataSource?.itemIdentifier(for: indexPath),
              let folder = folderByID[id] else {
            return false
        }
        return !folder.isDefault
    }

    override func didSelectItem(at indexPath: IndexPath) {
        guard !isDisabled,
              let id = dataSource?.itemIdentifier(for: indexPath),
              let folder = folderByID[id],
              !folder.isDefault else {
            return
        }
        onRequestEdit(folder)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !isDisabled,
              let indexPath = indexPaths.first,
              let id = dataSource?.itemIdentifier(for: indexPath),
              let folder = folderByID[id],
              !folder.isDefault else {
            return nil
        }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(
                    title: String(localized: "Edit Folder"),
                    image: UIImage(systemName: "pencil")
                ) { _ in
                    self?.onRequestEdit(folder)
                },
                UIAction(
                    title: String(localized: "Delete Folder"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    self?.onRequestDelete(folder)
                },
            ])
        }
    }

    private func update(_ current: [FavoriteFolderResult.FavoriteFolder]) {
        if current.isEmpty {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.text = String(localized: "No Folders")
            empty.image = UIImage(systemName: "folder")
            contentUnavailableConfiguration = empty
        } else {
            contentUnavailableConfiguration = nil
        }
        guard current.map(Self.fingerprint) != folders.map(Self.fingerprint) else { return }

        let previousByID = folderByID
        folders = current
        folderByID = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        let reconfigureIDs = folders.compactMap { folder -> Int? in
            guard let previous = previousByID[folder.id] else { return nil }
            return Self.fingerprint(previous) == Self.fingerprint(folder) ? nil : folder.id
        }
        if isViewLoaded {
            applySnapshot(reconfigureIDs: reconfigureIDs)
        }
    }

    private static func fingerprint(_ folder: FavoriteFolderResult.FavoriteFolder) -> String {
        "\(folder.id):\(folder.title):\(folder.intro ?? ""):\(folder.mediaCount ?? -1):\(folder.attr ?? -1)"
    }

    private func configureDataSource() {
        let cellReg = UICollectionView.CellRegistration<
            ManageFolderListCell,
            FavoriteFolderResult.FavoriteFolder
        > { cell, _, folder in
            cell.configure(folder: folder)
        }

        let source = UICollectionViewDiffableDataSource<Int, Int>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, id in
            guard let self, let folder = folderByID[id] else { return nil }
            return collectionView.dequeueConfiguredReusableCell(using: cellReg, for: indexPath, item: folder)
        }

        source.reorderingHandlers.canReorderItem = { [weak self] _ in
            !(self?.isDisabled ?? true)
        }
        source.reorderingHandlers.didReorder = { [weak self] transaction in
            guard let self else { return }
            let orderedIDs = transaction.finalSnapshot.itemIdentifiers
            let reordered = orderedIDs.compactMap { folderByID[$0] }
            folders = reordered
            runMutation { try await $0.performSortFolders(ids: orderedIDs) }
        }
        dataSource = source
    }

    private func applySnapshot(reconfigureIDs: [Int]) {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Int>()
        snapshot.appendSections([0])
        snapshot.appendItems(folders.map(\.id), toSection: 0)
        if !reconfigureIDs.isEmpty {
            let valid = Set(snapshot.itemIdentifiers)
            let targets = reconfigureIDs.filter { valid.contains($0) }
            if !targets.isEmpty {
                snapshot.reconfigureItems(targets)
            }
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}

@MainActor
private final class ManageFolderListCell: UICollectionViewListCell {
    private let folderIcon = UIKitFolderIconView(size: 36)
    private let heading = FavoriteFolderHeading(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .secondarySystemGroupedBackground
        backgroundConfiguration = background

        let stack = UIStackView(arrangedSubviews: [folderIcon, heading])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.alignment = .center
        stack.spacing = 12
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
        ])
        accessories = [.reorder(displayed: .always)]
    }

    func configure(folder: FavoriteFolderResult.FavoriteFolder) {
        folderIcon.refreshAccent()
        heading.configure(title: folder.title, count: folder.mediaCount, isPrivate: folder.isPrivate,
                          kind: folder.isDefault ? String(localized: "Default") : nil)
        accessibilityLabel = heading.accessibilityLabel
    }
}
