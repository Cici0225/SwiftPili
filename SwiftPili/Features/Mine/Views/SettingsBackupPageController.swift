import UIKit
import UniformTypeIdentifiers

@MainActor
final class SettingsBackupPageController: UITableViewController {
    enum Action: CaseIterable { case export, importFile }

    private var state = SettingsBackupPageState()
    private var identityRevision = AccountManager.shared.identityRevision
    private var session = AuthManager.shared.sessionGeneration
    private var tornDown = false
    private var picker: UIDocumentPickerViewController?
    private var exportFile: SettingsBackupExportFile?
    private var readTask: Task<Void, Never>?
    private let previewSheet = PageNavigationSheet()

    var status: SettingsBackupPageState.Status? {
        didSet {
            if oldValue != status, isViewLoaded { tableView.reloadData() }
        }
    }

    private let categories: [(title: String, symbol: String, tint: UIColor)] = [
        (String(localized: "Appearance, Layout & Theme"), "paintbrush.fill", .systemIndigo),
        (String(localized: "Playback, Quality & Codec"), "play.circle.fill", .systemBlue),
        (String(localized: "Danmaku, Subtitles & SponsorBlock"), "captions.bubble.fill", .systemPurple),
        (String(localized: "Equalizer, Video Enhancement & Haptics"), "sparkles.tv.fill", .systemOrange),
        (String(localized: "CDN, Multi-Connection & Cache Limits"), "network", .systemTeal),
        (String(localized: "Local Blocklists & AI Comment Filter"), "shield.lefthalf.filled", .systemRed),
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "backup")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: SettingsBackupPageController, _) in
            page.tableView.reloadData()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showPreviewIfReady()
    }

    func updateAccount(_ revision: UInt64) {
        guard !tornDown, revision != identityRevision || session != AuthManager.shared.sessionGeneration else { return }
        cancelInteractions()
        identityRevision = revision
        session = AuthManager.shared.sessionGeneration
        state = SettingsBackupPageState()
        status = nil
    }

    func tearDown() {
        tornDown = true
        cancelInteractions()
    }

    private func cancelInteractions() {
        readTask?.cancel()
        readTask = nil
        if let picker {
            releasePicker()
            if picker.presentingViewController != nil, !picker.isBeingDismissed { picker.dismiss(animated: false) }
        }
        previewSheet.dismiss(animated: false)
        if let pending = state.pending { state.resolve(id: pending.id, mode: nil) }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { status == nil ? 2 : 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: Action.allCases.count
        case 1: categories.count
        default: status == nil ? 0 : 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: String(localized: "Backup & Restore")
        case 1: String(localized: "Included Categories")
        default: nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 0 else { return nil }
        return String(localized: "Credentials, login cookies, and private account IDs are never included in backups.")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "backup", for: indexPath)
        var content = UIListContentConfiguration.cell()
        switch indexPath.section {
        case 0:
            switch Action.allCases[indexPath.row] {
            case .export:
                content = .backupAction(String(localized: "Export Settings Backup"),
                                        String(localized: "Save preferences and filter rules as a single JSON file"))
                content.image = UIImage(systemName: "square.and.arrow.up")
                content.imageProperties.tintColor = .systemBlue
            case .importFile:
                content = .backupAction(String(localized: "Import Settings Backup"),
                                        String(localized: "Overwrite all settings or merge filter rules only"))
                content.image = UIImage(systemName: "square.and.arrow.down")
                content.imageProperties.tintColor = .systemGreen
            }
        case 1:
            let category = categories[indexPath.row]
            content.text = category.title
            content.image = UIImage(systemName: category.symbol)
            content.imageProperties.tintColor = category.tint
        default:
            if let status {
                content.text = status.text
                content.image = UIImage(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                content.imageProperties.tintColor = status.isError ? .systemRed : .systemGreen
                content.imageToTextPadding = 10
            }
        }
        if indexPath.section != 2 { content.imageProperties.reservedLayoutSize = CGSize(width: 26, height: 0) }
        if indexPath.section != 0 { content.textProperties.font = .preferredFont(forTextStyle: .subheadline) }
        content.textProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.backgroundColor = .secondarySystemGroupedBackground
        cell.selectionStyle = indexPath.section == 0 ? .default : .none
        cell.accessibilityTraits = indexPath.section == 0 ? .button : .staticText
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath.section == 0 ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 0, Action.allCases.indices.contains(indexPath.row) else { return }
        guard view.window != nil, presentedViewController == nil,
              libraryNavigationOwner?.presentedViewController == nil,
              let picker = makePicker(for: Action.allCases[indexPath.row]) else { return }
        present(picker, animated: true)
        if picker.presentingViewController == nil { releasePicker() }
    }
}

extension SettingsBackupPageController: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private var isCurrent: Bool { !tornDown && session == AuthManager.shared.sessionGeneration }

    func makePicker(for action: Action) -> UIDocumentPickerViewController? {
        guard isCurrent, picker == nil, readTask == nil, state.pending == nil, previewSheet.root == nil else { return nil }
        let controller: UIDocumentPickerViewController
        switch action {
        case .export:
            defer { status = state.status }
            guard let data = state.prepareExport() else { return nil }
            do {
                let file = try SettingsBackupExportFile(data: data)
                exportFile = file
                controller = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
            } catch {
                state.finishExport(.failure(error))
                return nil
            }
        case .importFile:
            controller = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: true)
        }
        picker = controller
        controller.delegate = self
        controller.presentationController?.delegate = self
        return controller
    }

    private func releasePicker() {
        picker?.delegate = nil
        picker?.presentationController?.delegate = nil
        picker = nil
        exportFile = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if picker === controller { releasePicker() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === picker { releasePicker() }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker else { return }
        let exporting = exportFile != nil
        releasePicker()
        guard isCurrent, let url = urls.first else { return }
        if exporting {
            state.finishExport(.success(url))
            status = state.status
            return
        }
        readTask = Task { [weak self, weak controller, state] in
            await state.receiveImport(.success(url))
            guard let self, !Task.isCancelled, self.state === state else { return }
            self.readTask = nil
            self.status = state.status
            // A small JSON file can finish before Files leaves the screen. On iPad
            // a page sheet won't necessarily trigger viewDidAppear on its presenter.
            if let id = state.pending?.id, let controller, controller.presentingViewController != nil {
                let ready: @MainActor @Sendable () -> Void = { [weak self] in
                    guard let self, self.state.pending?.id == id else { return }
                    self.showPreviewIfReady()
                }
                if let transition = controller.transitionCoordinator,
                   transition.animate(alongsideTransition: nil, completion: { _ in
                       Task { @MainActor in ready() }
                   }) { return }
                if !controller.isBeingDismissed {
                    controller.dismiss(animated: true, completion: ready)
                    return
                }
            }
            self.showPreviewIfReady()
        }
    }

    private func showPreviewIfReady() {
        guard isCurrent, let pending = state.pending, previewSheet.root == nil, viewIfLoaded?.window != nil else { return }
        guard presentedViewController == nil else { return }
        let id = pending.id
        let preview = SettingsBackupPagePreviewController(preview: pending.preview) { [weak self] mode in
            guard let self, self.state.pending?.id == id else { return }
            self.state.resolve(id: id, mode: self.isCurrent ? mode : nil)
            self.status = self.state.status
            self.previewSheet.dismiss()
        }
        let shown = previewSheet.present(preview, from: self, detents: [.medium(), .large()]) { [weak state, weak preview] in
            preview?.tearDown()
            state?.resolve(id: id, mode: nil)
        }
        if !shown { state.resolve(id: id, mode: nil) }
    }
}

@MainActor
final class SettingsBackupPagePreviewController: UITableViewController {
    private let summary: [(String, String)]
    private let modes: [AppConfigurationImportMode] = [.overwriteAll, .mergeRulesOnly]
    private var resolve: ((AppConfigurationImportMode?) -> Void)?

    init(preview: AppConfigurationBackupPreview, resolve: @escaping (AppConfigurationImportMode?) -> Void) {
        let date = preview.exportedAt.formatted(.dateTime.year().month().day().hour().minute())
        var rows = [(String(localized: "Exported At"), date)]
        if let version = preview.appVersion { rows.append((String(localized: "App Version"), version)) }
        rows.append((String(localized: "Preference Entries"), String(preview.preferenceCount)))
        rows.append((String(localized: "Local Filter Rules"), String(preview.localFilterRuleCount)))
        rows.append((String(localized: "Danmaku Filter Rules"), String(preview.danmakuRuleCount)))
        summary = rows
        self.resolve = resolve
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Restore Backup")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.finish(nil)
        })
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "preview")
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (page: SettingsBackupPagePreviewController, _) in
            page.tableView.reloadData()
        }
    }

    func tearDown() { resolve = nil }

    private func finish(_ mode: AppConfigurationImportMode?) {
        let callback = resolve
        resolve = nil
        callback?(mode)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? summary.count : modes.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? String(localized: "Backup Summary") : String(localized: "Import Mode")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "preview", for: indexPath)
        var content: UIListContentConfiguration
        if indexPath.section == 0 {
            let (key, value) = summary[indexPath.row]
            content = .valueCell()
            content.text = key
            content.secondaryText = value
            content.textProperties.numberOfLines = 0
            content.secondaryTextProperties.numberOfLines = 0
            cell.selectionStyle = .none
            cell.accessibilityTraits = .staticText
        } else {
            switch modes[indexPath.row] {
            case .overwriteAll:
                content = .backupAction(String(localized: "Overwrite All Settings"),
                                        String(localized: "Replace all preferences and filter rules with this backup"))
                content.textProperties.color = .biliAccent
            case .mergeRulesOnly:
                content = .backupAction(String(localized: "Merge Filter Rules Only"),
                                        String(localized: "Keep current app settings and merge blocklists & danmaku rules"))
            }
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath.section == 1 && resolve != nil ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1, modes.indices.contains(indexPath.row) else { return }
        finish(modes[indexPath.row])
    }
}

private extension UIListContentConfiguration {
    @MainActor static func backupAction(_ title: String, _ detail: String) -> Self {
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title
        content.textProperties.numberOfLines = 0
        content.secondaryText = detail
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.textToSecondaryTextVerticalPadding = 2
        return content
    }
}
