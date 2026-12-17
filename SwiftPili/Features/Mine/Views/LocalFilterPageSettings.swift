import UIKit
import UniformTypeIdentifiers

@MainActor
final class LocalFilterPageSettings: LocalFilterPageController, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    var open: ((LocalFilterPageRoute) -> Void)?
    private weak var picker: UIDocumentPickerViewController?
    private var exportDirectory: URL?

    private enum Row {
        case enabled, collapse, link(LocalFilterPageRoute, String), export, load, clear
    }

    private let sections: [(String?, [Row])] = [
        (nil, [.enabled, .collapse]),
        (String(localized: "Local Filter Rules"), [
            .link(.ups, "person.slash"), .link(.videos, "eye.slash"),
            .link(.title, "text.magnifyingglass"), .link(.comment, "text.bubble"),
        ]),
        (String(localized: "Bilibili Cloud Filters"), [.link(.cloud, "icloud.and.arrow.down")]),
        (String(localized: "Backup & Management"), [.export, .load, .clear]),
    ]

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].1.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].0
    }

    func count(for route: LocalFilterPageRoute) -> String? {
        switch route {
        case .ups: return String(store.blockedUPs.count)
        case .videos: return String(store.blockedVideos.count)
        case .title, .comment:
            let rules = route == .title ? store.titleKeywords : store.commentKeywords
            return "\(rules.filter(\.isEnabled).count)/\(rules.count)"
        case .cloud, .settings: return nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        switch sections[path.section].1[path.row] {
        case .enabled:
            let title = String(localized: "Enable Filter")
            let cell = valueCell(title, symbol: "line.3.horizontal.decrease.circle")
            cell.selectionStyle = .none
            cell.accessoryView = toggle(title, value: store.isEnabled) { [store] in store.isEnabled = $0 }
            return cell
        case .collapse:
            let title = String(localized: "Collapse Filtered Comments")
            let cell = valueCell(title, symbol: "rectangle.compress.vertical")
            cell.selectionStyle = .none
            cell.accessoryView = toggle(title, value: store.collapseFilteredComments) { [store] in
                store.collapseFilteredComments = $0
            }
            return cell
        case .link(let route, let symbol):
            let title = route == .cloud ? String(localized: "Import Cloud Filters") : route.title
            let cell = valueCell(title, symbol: symbol, value: count(for: route))
            cell.accessoryType = .disclosureIndicator
            return cell
        case .export: return valueCell(String(localized: "Export Rules (JSON)"), symbol: "square.and.arrow.up")
        case .load: return valueCell(String(localized: "Import Rules (JSON)"), symbol: "square.and.arrow.down")
        case .clear:
            return valueCell(String(localized: "Clear All Local Rules"), symbol: "trash", destructive: true,
                             enabled: store.totalRuleCount > 0)
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !retired, presentedViewController == nil else { return }
        switch sections[path.section].1[path.row] {
        case .link(let route, _): open?(route)
        case .clear: confirmClear(at: path)
        case .load: showPicker(export: false)
        case .export: showPicker(export: true)
        case .enabled, .collapse: break
        }
    }

    private func confirmClear(at path: IndexPath) {
        guard store.totalRuleCount > 0 else { return }
        let snapshot = store.makeBackup()
        let dialog = UIAlertController(
            title: String(localized: "Clear all local filter rules?"),
            message: String(localized: "This removes all locally blocked UPs, videos, and keyword rules on this device. Your Bilibili account blacklist is not affected."),
            preferredStyle: .actionSheet
        )
        dialog.addAction(UIAlertAction(title: String(localized: "Clear All Local Rules"), style: .destructive) { [weak self] _ in
            self?.clearConfirmed(snapshot)
        })
        dialog.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        dialog.popoverPresentationController?.sourceView = tableView
        dialog.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
        alert = dialog
        present(dialog, animated: true)
    }

    func clearConfirmed(_ snapshot: LocalContentFilterBackup) {
        guard !retired, store.totalRuleCount > 0, snapshot.blockedUPs == store.blockedUPs,
              snapshot.blockedVideos == store.blockedVideos, snapshot.titleKeywords == store.titleKeywords,
              snapshot.commentKeywords == store.commentKeywords else { return }
        store.clearAllRules()
        offerUndo(snapshot, message: String(localized: "Cleared"), symbol: "trash")
    }

    private func showPicker(export: Bool) {
        guard picker == nil else { return }
        let controller: UIDocumentPickerViewController
        if export {
            do {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                exportDirectory = directory
                let file = directory.appendingPathComponent("SwiftPili-ContentFilters.json")
                try store.exportJSONData().write(to: file, options: .atomic)
                controller = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
            } catch {
                finishPicker()
                showError(String(localized: "Export Failed"), error)
                return
            }
        } else {
            controller = UIDocumentPickerViewController(forOpeningContentTypes: [.json])
            controller.allowsMultipleSelection = false
        }
        controller.delegate = self
        controller.presentationController?.delegate = self
        picker = controller
        present(controller, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker, !retired else { return }
        defer { finishPicker() }
        guard let url = urls.first else { return }
        if exportDirectory != nil {
            AppNoticeCenter.shared.show(String(localized: "Filter rules exported"), style: .success)
            return
        }
        do {
            let summary = try importFile(url)
            showImportCount(summary.totalAdded, empty: String(localized: "All rules in the file already exist locally"))
        } catch {
            showError(String(localized: "Import Failed"), error)
        }
    }

    func importFile(_ url: URL) throws -> LocalContentFilterImportSummary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try store.importJSONData(Data(contentsOf: url), merge: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if controller === picker { finishPicker() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === picker { finishPicker() }
    }

    private func finishPicker() {
        picker?.delegate = nil
        picker?.presentationController?.delegate = nil
        picker = nil
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
        exportDirectory = nil
    }

    private func showError(_ title: String, _ error: any Error) {
        let dialog = UIAlertController(title: title, message: error.localizedDescription, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        let display = { [weak self] in
            guard let self, !self.retired, self.viewIfLoaded?.window != nil else { return }
            self.alert = dialog
            self.present(dialog, animated: true)
        }
        if let picker, picker.presentingViewController != nil {
            picker.dismiss(animated: true, completion: display)
        } else {
            display()
        }
    }

    override func tearDown() {
        super.tearDown()
        open = nil
        picker?.dismiss(animated: false)
        finishPicker()
    }
}
