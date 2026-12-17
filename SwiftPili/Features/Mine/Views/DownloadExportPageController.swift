import Observation
import UIKit

@MainActor
final class DownloadExportPageController: UITableViewController {
    private let source: DownloadExportSource
    private let session: DownloadExportPageSession
    private let close: () -> Void
    private var form: DownloadExportPageState
    private var preparation: Task<Void, Never>?
    private var preparationError: String?
    private var pendingError: String?
    private var starting = false
    private var retired = false
    private let filenameCell = UITableViewCell()
    private let filename = UITextField()
    private var sections: [(title: String?, rows: [UITableViewCell], footer: String?)] = []

    init(source: DownloadExportSource, session: DownloadExportPageSession = .shared, close: @escaping () -> Void) {
        self.source = source
        self.session = session
        self.close = close
        form = DownloadExportPageState(filename: source.title)
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Export video")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Close")) { [weak self] _ in
            self?.tearDown()
            self?.close()
        })
        let submit = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Export")) { [weak self] _ in
            self?.start()
        })
        submit.style = .done
        navigationItem.rightBarButtonItem = submit
        tableView.keyboardDismissMode = .interactive
        filename.placeholder = String(localized: "File name")
        filename.accessibilityLabel = filename.placeholder
        filename.text = form.filename
        filename.autocorrectionType = .no
        filename.clearButtonMode = .whileEditing
        filename.font = .preferredFont(forTextStyle: .body)
        filename.adjustsFontForContentSizeCategory = true
        filename.returnKeyType = .done
        filename.addAction(UIAction { [weak self] _ in self?.filename.resignFirstResponder() }, for: .editingDidEndOnExit)
        filename.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            form.filename = filename.text ?? ""
            updateSubmit()
        }, for: .editingChanged)
        filenameCell.selectionStyle = .none
        filename.translatesAutoresizingMaskIntoConstraints = false
        filenameCell.contentView.addSubview(filename)
        let margins = filenameCell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            filename.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            filename.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            filename.topAnchor.constraint(equalTo: margins.topAnchor),
            filename.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
        observeBusy()
        prepare()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let pendingError { showError(pendingError) }
    }

    func tearDown() {
        retired = true
        preparation?.cancel()
    }

    private func observeBusy() {
        guard !retired else { return }
        withObservationTracking {
            updateSubmit()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeBusy() }
        }
    }

    private func updateSubmit() {
        navigationItem.rightBarButtonItem?.isEnabled = !session.exports.hasActiveOperation && !starting && form.options != nil
    }

    private func prepare() {
        preparation?.cancel()
        preparationError = nil
        reloadForm()
        preparation = Task { [weak self, session, source] in
            do {
                let inventory = try await session.exports.prepare(source: source)
                guard let self, !Task.isCancelled else { return }
                form.prepare(inventory)
                if form.modes.isEmpty {
                    preparationError = String(localized: "No supported export recipe is available for these local tracks.")
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                preparationError = error.localizedDescription
            }
            guard let self else { return }
            reloadForm()
            if let preparationError { showError(preparationError) }
        }
    }

    private func start() {
        guard !starting, !session.exports.hasActiveOperation, let options = form.options else { return }
        starting = true
        updateSubmit()
        Task { [weak self, session, source] in
            guard self?.retired == false else { return }
            do {
                try await session.start(source: source, options: options)
                if self?.retired == false { self?.close() }
            } catch {
                self?.starting = false
                self?.updateSubmit()
                self?.showError(error.localizedDescription)
            }
        }
    }

    private func showError(_ message: String) {
        guard !retired else { return }
        guard view.window != nil, presentedViewController == nil else {
            pendingError = message
            return
        }
        pendingError = nil
        present(downloadExportErrorAlert(message), animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        sections[indexPath.section].rows[indexPath.row]
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        sections[section].footer
    }

    private func reloadForm() {
        let previousCount = sections.count
        let previousFooter = sections.first?.footer
        let fileFooter = form.mode == .audioOnly
            ? String(localized: "M4A — Save to Files or Share after extraction finishes.")
            : String(localized: "MP4 — Save to Photos, Files, or Share after export finishes.")
        sections = [(String(localized: "File"), [filenameCell], fileFooter)]
        if let preparationError {
            let failure = row(String(localized: "Export failed"), color: .systemRed)
            failure.accessoryView = UIButton(type: .system, primaryAction: UIAction(title: String(localized: "Details")) { [weak self] _ in
                self?.showError(preparationError)
            })
            failure.accessoryView?.sizeToFit()
            let retry = row(String(localized: "Retry"), color: .biliAccent)
            retry.selectionStyle = .default
            retry.accessibilityTraits.insert(.button)
            sections.append((nil, [failure, retry], nil))
        } else if let inventory = form.inventory {
            sections.append((String(localized: "Local source"), sourceRows(inventory), nil))
            sections.append((String(localized: "Output"), outputRows(inventory), outputFooter(inventory)))
        } else {
            let loading = row(String(localized: "Reading local tracks…"))
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            loading.accessoryView = spinner
            sections.append((nil, [loading], nil))
        }
        if filename.isFirstResponder, previousCount > 0, previousFooter == fileFooter {
            // Probing can finish while the user is still editing the filename.
            tableView.performBatchUpdates {
                tableView.deleteSections(IndexSet(1..<previousCount), with: .none)
                tableView.insertSections(IndexSet(1..<sections.count), with: .none)
            }
        } else {
            tableView.reloadData()
        }
        updateSubmit()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if preparationError != nil, indexPath == IndexPath(row: 1, section: 1) { prepare() }
    }

    private func row(_ title: String, _ detail: String? = nil, color: UIColor = .label) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        var content = UIListContentConfiguration.valueCell()
        content.text = title
        content.textProperties.color = color
        content.textProperties.numberOfLines = 0
        content.secondaryText = detail
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        return cell
    }

    private func sourceRows(_ inventory: ExportMediaInventory) -> [UITableViewCell] {
        var rows = [
            row(String(localized: "Video"), inventory.videoCodec),
            row(String(localized: "Dimensions"), "\(inventory.width) × \(inventory.height)"),
        ]
        if let audio = inventory.audioCodec { rows.append(row(String(localized: "Audio"), audio)) }
        if let profile = inventory.dolbyVisionProfile {
            rows.append(row(String(localized: "Dolby Vision"), "Profile \(profile)"))
        } else {
            rows.append(row(String(localized: "Color"), inventory.hdr ? "HDR" : "SDR"))
        }
        return rows
    }

    private func outputRows(_ inventory: ExportMediaInventory) -> [UITableViewCell] {
        let mode = menuRow(String(localized: "Mode"), form.modes, \.mode) { value in
            switch value {
            case .original: String(localized: "Original tracks")
            case .transcode: String(localized: "Transcode MP4")
            case .audioOnly: String(localized: "Audio Only (M4A)")
            }
        }
        guard form.mode == .transcode else { return [mode] }
        var rows = [
            mode,
            menuRow(String(localized: "Codec"), form.codecs, \.codec) { $0 == .h264 ? "H.264" : "HEVC" },
            menuRow(String(localized: "Color"), form.colors, \.color) {
                $0 == .sdr ? "SDR" : String(localized: "Source HDR")
            },
            menuRow(String(localized: "Resolution"), form.resolutions, \.resolution) { value in
                switch value {
                case .source: String(localized: "Source size")
                case .hd720: "720p"
                case .hd1080: "1080p"
                case .uhd4K: "4K"
                }
            },
        ]
        if inventory.audioCodec != nil {
            let title = String(localized: "Include local audio")
            let cell = row(title)
            let toggle = UISwitch()
            toggle.isOn = form.includeAudio
            toggle.onTintColor = .biliAccent
            toggle.accessibilityLabel = title
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                self?.form.includeAudio = toggle?.isOn == true
            }, for: .valueChanged)
            cell.accessoryView = toggle
            rows.append(cell)
        }
        return rows
    }

    private func menuRow<Value: Equatable>(
        _ title: String, _ values: [Value], _ key: WritableKeyPath<DownloadExportPageState, Value>,
        label: (Value) -> String
    ) -> UITableViewCell {
        let cell = row(title)
        let selected = form[keyPath: key]
        let button = UIButton(type: .system)
        button.accessibilityLabel = title
        button.accessibilityValue = label(selected)
        button.menu = UIMenu(children: values.map { value in
            UIAction(title: label(value), state: value == selected ? .on : .off) { [weak self] _ in
                guard let self else { return }
                form[keyPath: key] = value
                form.reconcileRecipe()
                reloadForm()
            }
        })
        button.showsMenuAsPrimaryAction = true
        button.changesSelectionAsPrimaryAction = true
        button.sizeToFit()
        cell.accessoryView = button
        return cell
    }

    private func outputFooter(_ inventory: ExportMediaInventory) -> String {
        switch form.mode {
        case .audioOnly:
            return String(localized: "Extracts the local audio track into a standalone M4A file for music, podcasts, or offline listening.")
        case .original:
            return String(localized: "Preserves source video, audio and available HDR / Dolby information without re-encoding.")
        case .transcode:
            return [
                String(localized: "Fits within the selected resolution without enlarging the source."),
                String(localized: "Transcoding removes Dolby Vision metadata."),
                inventory.audioCodec == nil ? String(localized: "No local audio track — silent export.")
                    : String(localized: "Included audio becomes AAC and loses Dolby / Atmos information."),
            ].joined(separator: "\n")
        }
    }
}

@MainActor
func downloadExportErrorAlert(_ message: String) -> UIAlertController {
    let alert = UIAlertController(title: String(localized: "Export Failed"), message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: String(localized: "Copy"), style: .default) { _ in
        UIPasteboard.general.string = message
    })
    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
    return alert
}
