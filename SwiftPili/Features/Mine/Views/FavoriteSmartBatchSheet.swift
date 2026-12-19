import Observation
import UIKit

@MainActor
final class FavoriteSmartBatchController: UIViewController, UITextFieldDelegate, UITextViewDelegate {
    typealias Organizer = FavoriteBatchOrganizerViewModel
    private let organizer: Organizer
    private let scroll = UIScrollView()
    private let form = UIStackView()
    private let rules = UIStackView()
    private let filters = UIStackView()
    private let filterFields = UIStackView()
    private let summary = UIStackView()
    private let actions = UIStackView()
    private let destination = UIStackView()
    private let newFolder = UIStackView()
    private let existing = UIStackView()
    private let plan = UIStackView()
    private let execution = UIStackView()
    private let scope = UISegmentedControl(items: [String(localized: "First N"), String(localized: "Last N"),
                                                  String(localized: "Range"), String(localized: "All Matches")])
    private let presets = UISegmentedControl(items: FavoriteBatchLimits.presetCounts.map(String.init))
    private let count = UITextField()
    private let start = UITextField()
    private let end = UITextField()
    private let minimum = UITextField()
    private let maximum = UITextField()
    private let keyword = UITextField()
    private let folderTitle = UITextField()
    private let intro = UITextView()
    private let introHint = UILabel()
    private let filterToggle = UIButton(type: .system)
    private let durationRow = UIStackView()
    private let rangeRow = UIStackView()
    private let countRow = UIStackView()
    private let destinationMode = UISegmentedControl(items: Organizer.DestinationMode.allCases.map(\.label))
    private let rescan = UIBarButtonItem()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var keywordTask: Task<Void, Never>?
    private var foldersTask: Task<Void, Never>?
    private var closed = false
    private lazy var loadingItem = UIBarButtonItem(customView: spinner)

    init(organizer: Organizer) {
        self.organizer = organizer
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Smart Batch Organize")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.close()
        })
        rescan.primaryAction = UIAction(image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
            self?.commitKeyword(forceReload: true)
        }
        rescan.accessibilityLabel = String(localized: "Rescan Folder")
        view.backgroundColor = .systemGroupedBackground
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        form.axis = .vertical
        form.spacing = 18
        form.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(form)
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            form.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16),
            form.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -24),
            form.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            form.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            form.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
        ])
        for stack in [filterFields, newFolder, existing, plan] {
            stack.axis = .vertical
            stack.spacing = 10
        }
        buildRules()
        buildFilters()
        section(summary)
        section(actions, String(localized: "Batch Action"))
        menu(actions, String(localized: "Action"), FavoriteBatchActionKind.allCases, organizer.action,
             label: { $0.title }, icon: { $0.systemImage }) { controller, action in
            controller.organizer.action = action
        }
        buildDestination()
        section(execution)
        observe()
        guard !closed else { return }
        observeFolders()
        loadFolders()
        organizer.triggerScan()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // The preview may cover the organizer completely in compact height.
        if isBeingDismissed || navigationController?.isBeingDismissed == true || presentingViewController == nil {
            tearDown()
        }
    }

    private func close() {
        guard !organizer.isExecuting else { return }
        tearDown()
        dismiss(animated: true)
    }

    private func tearDown() {
        guard !closed else { return }
        closed = true
        keywordTask?.cancel()
        foldersTask?.cancel()
        organizer.cancelAllWork()
    }

    private func loadFolders() {
        foldersTask = Task { [organizer] in await organizer.loadFoldersIfNeeded(force: true) }
    }

    private func observe() {
        guard !closed else { return }
        withObservationTracking {
            guard organizer.isCurrentAccount else {
                tearDown()
                navigationController?.presentingViewController?.dismiss(animated: true)
                return
            }
            render()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    // Keep editors mounted while scan results and progress change, including during IME composition.
    private func section(_ stack: UIStackView, _ heading: String? = nil) {
        stack.axis = .vertical
        stack.spacing = 12
        stack.backgroundColor = .secondarySystemGroupedBackground
        stack.layer.cornerRadius = 8
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = .init(top: 14, leading: 14, bottom: 14, trailing: 14)
        form.addArrangedSubview(stack)
        if let heading { label(stack, heading, .headline, .label) }
    }

    private func label(_ stack: UIStackView, _ text: String, _ style: UIFont.TextStyle = .footnote,
                       _ color: UIColor = .secondaryLabel) {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textColor = color
        label.text = text
        if style == .headline { label.accessibilityTraits.insert(.header) }
        stack.addArrangedSubview(label)
    }

    private func button(_ stack: UIStackView, _ text: String, _ icon: String, destructive: Bool = false,
                        enabled: Bool = true, primary: Bool = false,
                        perform: @escaping (FavoriteSmartBatchController, UIButton) -> Void) {
        var config: UIButton.Configuration = primary ? .filled() : .tinted()
        config.title = text
        config.image = UIImage(systemName: icon)
        config.imagePadding = 8
        config.titleLineBreakMode = .byWordWrapping
        config.baseBackgroundColor = destructive ? .systemRed : .biliAccent
        if !primary { config.baseForegroundColor = destructive ? .systemRed : .biliAccent }
        let button = UIButton(configuration: config)
        button.isEnabled = enabled
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button, !closed, organizer.isCurrentAccount else { return }
            perform(self, button)
        }, for: .touchUpInside)
        stack.addArrangedSubview(button)
    }

    private func menu<T: Equatable>(_ stack: UIStackView, _ title: String, _ options: [T], _ selected: T,
                                    label: (T) -> String, icon: (T) -> String? = { _ in nil },
                                    choose: @escaping (FavoriteSmartBatchController, T) -> Void) {
        var config = UIButton.Configuration.plain()
        config.subtitle = title
        config.titleLineBreakMode = .byWordWrapping
        config.imagePadding = 6
        config.contentInsets = .zero
        let picker = UIButton(configuration: config)
        picker.contentHorizontalAlignment = .leading
        picker.showsMenuAsPrimaryAction = true
        picker.changesSelectionAsPrimaryAction = true
        picker.menu = UIMenu(options: .singleSelection, children: options.map { option in
            UIAction(title: label(option), image: icon(option).flatMap { UIImage(systemName: $0) },
                     state: selected == option ? .on : .off) { [weak self] _ in
                guard let self, !closed, organizer.isCurrentAccount, !organizer.isExecuting else { return }
                view.endEditing(true)
                choose(self, option)
            }
        })
        picker.accessibilityLabel = title
        stack.addArrangedSubview(picker)
    }

    private func toggle(_ stack: UIStackView, _ title: String, _ hint: String, _ key: ReferenceWritableKeyPath<Organizer, Bool>) {
        let control = UISwitch()
        control.isOn = organizer[keyPath: key]
        control.accessibilityLabel = title
        control.accessibilityHint = hint
        control.addAction(UIAction { [weak organizer, weak control] _ in
            if let control { organizer?[keyPath: key] = control.isOn }
        }, for: .valueChanged)
        let text = UIStackView()
        text.axis = .vertical
        text.spacing = 3
        label(text, title, .body, .label)
        label(text, hint)
        let row = UIStackView(arrangedSubviews: [text, control])
        row.spacing = 10
        row.alignment = .center
        stack.addArrangedSubview(row)
    }

    private func field(_ stack: UIStackView, _ input: UITextField, _ prompt: String, value: String = "", numeric: Bool = false) {
        input.text = value
        input.placeholder = prompt
        input.accessibilityLabel = prompt
        input.font = .preferredFont(forTextStyle: .body)
        input.adjustsFontForContentSizeCategory = true
        input.borderStyle = .roundedRect
        input.autocorrectionType = .no
        input.autocapitalizationType = .none
        input.delegate = self
        if numeric { input.keyboardType = .numberPad }
        input.addAction(UIAction { [weak self, weak input] _ in
            if let input { self?.inputChanged(input) }
        }, for: .editingChanged)
        stack.addArrangedSubview(input)
    }

    private func buildRules() {
        section(rules, String(localized: "Selection Rule"))
        menu(rules, String(localized: "Sort Order"), FavoriteBatchSortBasis.allCases, organizer.rule.sortBasis,
             label: { $0.label }) { controller, basis in
            controller.organizer.rule.sortBasis = basis
            controller.organizer.triggerScan()
        }
        scope.accessibilityLabel = String(localized: "Selection Scope")
        scope.apportionsSegmentWidthsByContent = true
        scope.selectedSegmentIndex = 0
        scope.addAction(UIAction { [weak self] _ in self?.syncSlice() }, for: .valueChanged)
        rules.addArrangedSubview(scope)
        presets.addAction(UIAction { [weak self] _ in
            guard let self, FavoriteBatchLimits.presetCounts.indices.contains(presets.selectedSegmentIndex) else { return }
            count.text = String(FavoriteBatchLimits.presetCounts[presets.selectedSegmentIndex])
            syncSlice()
        }, for: .valueChanged)
        rules.addArrangedSubview(presets)
        countRow.spacing = 8
        label(countRow, String(localized: "Custom Count"), .body, .label)
        field(countRow, count, "100", value: "100", numeric: true)
        count.accessibilityLabel = String(localized: "Custom Count")
        count.textAlignment = .right
        rules.addArrangedSubview(countRow)
        label(rangeRow, String(localized: "Index Range (1-based)"))
        rangeRow.axis = .vertical
        rangeRow.spacing = 6
        let pair = UIStackView()
        pair.distribution = .fillEqually
        pair.spacing = 10
        field(pair, start, "1", value: "1", numeric: true)
        field(pair, end, "100", value: "100", numeric: true)
        start.accessibilityLabel = String(localized: "Min")
        end.accessibilityLabel = String(localized: "Max")
        rangeRow.addArrangedSubview(pair)
        rules.addArrangedSubview(rangeRow)
        if let total = organizer.reportedTotalCount, total > 0 {
            label(rules, String(format: String(localized: "Current folder: %@ (%lld items)"), organizer.sourceTitle, total))
        } else { label(rules, organizer.sourceTitle) }
        syncSlice()
    }

    private func syncSlice() {
        let index = scope.selectedSegmentIndex
        countRow.isHidden = index > 1
        presets.isHidden = countRow.isHidden
        rangeRow.isHidden = index != 2
        let n = max(1, count.number ?? 100)
        presets.selectedSegmentIndex = FavoriteBatchLimits.presetCounts.firstIndex(of: count.number ?? 0) ?? UISegmentedControl.noSegment
        switch index {
        case 0: organizer.rule.slice = .first(n)
        case 1: organizer.rule.slice = .last(n)
        case 2:
            let first = max(1, start.number ?? 1)
            organizer.rule.slice = .range(start: first, end: max(1, end.number ?? first))
        default: organizer.rule.slice = .all
        }
    }

    private func buildFilters() {
        section(filters)
        filterFields.isHidden = true
        filterToggle.contentHorizontalAlignment = .leading
        filterToggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if !filterFields.isHidden { filterFields.endEditing(true) }
            filterFields.isHidden.toggle()
            updateFilterTitle()
        }, for: .touchUpInside)
        filters.addArrangedSubview(filterToggle)
        filters.addArrangedSubview(filterFields)
        if !organizer.partitions.isEmpty {
            let partitions = organizer.partitions
            menu(filterFields, String(localized: "Partition"), [0] + partitions.map(\.tid), organizer.rule.tid, label: { tid in
                guard let item = partitions.first(where: { $0.tid == tid }) else { return String(localized: "All Partitions") }
                return "\(item.name) (\(item.count))"
            }) { controller, tid in
                controller.organizer.rule.tid = tid
                controller.organizer.triggerScan()
            }
        }
        field(filterFields, keyword, String(localized: "Keyword (title or uploader)"), value: organizer.rule.keyword)
        keyword.accessibilityIdentifier = "favoriteBatch.keyword"
        keyword.returnKeyType = .search
        keyword.clearButtonMode = .whileEditing
        let durations: [FavoriteBatchDurationFilter] = [.any, .underFiveMinutes, .fiveToThirtyMinutes, .overThirtyMinutes,
                                                        .custom(minMinutes: nil, maxMinutes: nil)]
        menu(filterFields, String(localized: "Duration"), durations, organizer.rule.duration, label: { mode in
            switch mode {
            case .any: String(localized: "Any Duration")
            case .underFiveMinutes: String(localized: "Under 5 min")
            case .fiveToThirtyMinutes: String(localized: "5-30 min")
            case .overThirtyMinutes: String(localized: "Over 30 min")
            case .custom: String(localized: "Custom")
            }
        }) { controller, mode in
            if case .custom = mode {
                controller.durationRow.isHidden = false
                controller.syncDuration()
            } else {
                controller.durationRow.isHidden = true
                controller.organizer.rule.duration = mode
                controller.organizer.triggerScan()
            }
        }
        durationRow.isHidden = true
        durationRow.spacing = 8
        durationRow.alignment = .center
        label(durationRow, String(localized: "Minutes"))
        field(durationRow, minimum, String(localized: "Min"), numeric: true)
        field(durationRow, maximum, String(localized: "Max"), numeric: true)
        minimum.widthAnchor.constraint(equalTo: maximum.widthAnchor).isActive = true
        filterFields.addArrangedSubview(durationRow)
        menu(filterFields, String(localized: "Video Status"), FavoriteBatchAvailabilityFilter.allCases,
             organizer.rule.availability, label: { $0.label }) { controller, status in
            controller.organizer.rule.availability = status
            controller.organizer.triggerScan()
        }
    }

    private func syncDuration() {
        organizer.rule.duration = .custom(minMinutes: minimum.number, maxMinutes: maximum.number)
        organizer.triggerScan()
    }

    private func updateFilterTitle() {
        let rule = organizer.rule
        let active = [rule.tid > 0, !rule.normalizedKeyword.isEmpty, rule.duration.isActive, rule.availability.isActive].filter { $0 }.count
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: filterFields.isHidden ? "chevron.forward" : "chevron.down")
        config.imagePadding = 8
        config.contentInsets = .zero
        config.title = String(localized: "Optional Filters")
        config.subtitle = active == 0 ? String(localized: "None") : String(format: String(localized: "%lld active"), active)
        filterToggle.configuration = config
    }

    private var keywordDraft: String {
        (keyword.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var inputsCommitted: Bool {
        keywordDraft == organizer.rule.normalizedKeyword && intro.markedTextRange == nil &&
            [keyword, folderTitle, count, start, end, minimum, maximum].allSatisfy { $0.markedTextRange == nil }
    }

    private func inputChanged(_ input: UITextField) {
        guard !closed, !organizer.isExecuting else { return }
        if input === keyword { keywordTask?.cancel() }
        guard input.markedTextRange == nil else { render(); return }
        switch input {
        case keyword:
            if keywordDraft.isEmpty {
                commitKeyword()
            } else if keywordDraft != organizer.rule.normalizedKeyword {
                keywordTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
                    guard !Task.isCancelled else { return }
                    self?.commitKeyword()
                }
            }
            render()
        case folderTitle: organizer.newFolderTitle = input.text ?? ""
        case minimum, maximum: syncDuration()
        default: syncSlice()
        }
    }

    private func commitKeyword(forceReload: Bool = false) {
        guard !closed, !organizer.isExecuting, keyword.markedTextRange == nil else { return }
        keywordTask?.cancel()
        guard forceReload || keywordDraft != organizer.rule.normalizedKeyword else { return }
        organizer.rule.keyword = keywordDraft
        organizer.triggerScan(forceReload: forceReload)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField.markedTextRange == nil else { return false }
        if textField === keyword { commitKeyword() }
        return textField.resignFirstResponder()
    }

    func textViewDidChange(_ textView: UITextView) {
        introHint.isHidden = !textView.text.isEmpty
        guard textView.markedTextRange == nil else { render(); return }
        organizer.newFolderIntro = textView.text
    }

    private func buildDestination() {
        section(destination, String(localized: "Destination & Capacity"))
        destinationMode.accessibilityLabel = String(localized: "Target")
        destinationMode.accessibilityIdentifier = "favoriteBatch.destination"
        destinationMode.selectedSegmentIndex = Organizer.DestinationMode.allCases.firstIndex(of: organizer.destinationMode) ?? 0
        destinationMode.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            destination.endEditing(true)
            organizer.destinationMode = Organizer.DestinationMode.allCases[destinationMode.selectedSegmentIndex]
        }, for: .valueChanged)
        destination.addArrangedSubview(destinationMode)
        destination.addArrangedSubview(existing)
        destination.addArrangedSubview(newFolder)
        field(newFolder, folderTitle, String(localized: "Folder Title"), value: organizer.newFolderTitle)
        folderTitle.accessibilityIdentifier = "favoriteBatch.folderTitle"
        intro.delegate = self
        intro.text = organizer.newFolderIntro
        intro.font = .preferredFont(forTextStyle: .body)
        intro.adjustsFontForContentSizeCategory = true
        intro.backgroundColor = .tertiarySystemFill
        intro.layer.cornerRadius = 6
        introHint.text = String(localized: "Description (optional)")
        introHint.font = intro.font
        introHint.adjustsFontForContentSizeCategory = true
        introHint.textColor = .placeholderText
        introHint.isHidden = !intro.text.isEmpty
        introHint.isAccessibilityElement = false
        intro.accessibilityLabel = introHint.text
        introHint.translatesAutoresizingMaskIntoConstraints = false
        intro.addSubview(introHint)
        let introHeight = intro.heightAnchor.constraint(equalToConstant: 92)
        introHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            introHeight,
            introHint.leadingAnchor.constraint(equalTo: intro.frameLayoutGuide.leadingAnchor, constant: 5),
            introHint.trailingAnchor.constraint(equalTo: intro.frameLayoutGuide.trailingAnchor, constant: -5),
            introHint.topAnchor.constraint(equalTo: intro.frameLayoutGuide.topAnchor, constant: 8),
        ])
        newFolder.addArrangedSubview(intro)
        toggle(newFolder, String(localized: "Private Folder"), String(localized: "Only visible to you"), \.newFolderIsPrivate)
        toggle(destination, String(localized: "Auto-Split Over 1,000 Items"),
               String(localized: "Creates numbered folders with the same privacy when full"), \.autoSplitOverflow)
        destination.addArrangedSubview(plan)
    }

    // Keep an open folder menu intact as pages of scan results arrive.
    private func observeFolders() {
        guard !closed else { return }
        withObservationTracking {
            existing.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if organizer.isLoadingFolders {
                label(existing, String(localized: "Loading folders…"))
            } else if let error = organizer.foldersError {
                label(existing, error, .body, .systemRed)
                button(existing, String(localized: "Retry"), "arrow.clockwise") { controller, _ in controller.loadFolders() }
            } else if organizer.availableFolders.isEmpty {
                label(existing, String(localized: "No other folders available. Switch to New Folder above."))
            } else {
                let folders = organizer.availableFolders
                let selected = folders.firstIndex { $0.id == organizer.selectedExistingFolderID } ?? 0
                menu(existing, String(localized: "Existing Folder"), Array(folders.indices), selected,
                     label: { folders[$0].title }, icon: { folders[$0].isPrivate ? "lock.fill" : "folder" }) { controller, index in
                    controller.organizer.selectedExistingFolderID = folders[index].id
                }
                if let folder = organizer.selectedExistingFolder {
                    let saved = max(0, folder.mediaCount ?? 0)
                    label(existing, String(format: String(localized: "Saved %lld / 1000 / %lld slots left"),
                                           saved, max(0, FavoriteBatchLimits.folderCapacity - saved)))
                }
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFolders() }
        }
    }

    private func renderDestination(_ volume: FavoriteBatchVolumePlan?) {
        destination.isHidden = !organizer.action.requiresDestination
        guard !destination.isHidden else { return }
        newFolder.isHidden = organizer.destinationMode != .createNew
        existing.isHidden = !newFolder.isHidden
        plan.arrangedSubviews.forEach { $0.removeFromSuperview() }
        plan.isHidden = volume == nil || !organizer.isScanReady || !inputsCommitted
        guard !plan.isHidden, let volume else { return }
        label(plan, String(localized: "Transfer Plan"), .headline, .label)
        for segment in volume.segments {
            let target = segment.target
            var parts = [target.title, String(format: String(localized: "%lld items"), segment.count)]
            if target.isNewFolder { parts.append(String(localized: "New Folder")) }
            if target.isPrivate { parts.append(String(localized: "Private")) }
            label(plan, parts.joined(separator: " / "), .subheadline, .label)
        }
        if volume.droppedOverflowCount > 0 {
            label(plan, String(format: String(localized: "%lld overflow items skipped (folder 1,000-item limit)"),
                               volume.droppedOverflowCount), .footnote, .systemOrange)
        }
    }
}

private extension UITextField {
    var number: Int? { Int((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
}

private extension FavoriteBatchOrganizerViewModel.ScanState {
    var status: (text: String, action: String?)? {
        switch self {
        case .idle, .scanningFast:
            return (String(localized: "Fast-scanning folder ID snapshot…"), nil)
        case let .scanningDeep(page, scanned):
            let progress = String(format: String(localized: "Scanning page %lld…"), page)
            let count = String(format: String(localized: "%lld items scanned"), scanned)
            return ("\(progress)\n\(count)", String(localized: "Cancel"))
        case .cancelled: return (String(localized: "Scan Cancelled"), String(localized: "Rescan"))
        case let .failed(message): return (String(localized: "Scan Failed") + "\n" + message, String(localized: "Retry"))
        case .ready: return nil
        }
    }
}

private extension FavoriteSmartBatchController {
    func render() {
        let running = organizer.isExecuting
        navigationController?.isModalInPresentation = running
        navigationItem.leftBarButtonItem?.isEnabled = !running
        rescan.isEnabled = !running
        if organizer.isScanning {
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = loadingItem
        } else {
            spinner.stopAnimating()
            navigationItem.rightBarButtonItem = rescan
        }
        for group in [rules, filters, summary, actions, destination] {
            group.isUserInteractionEnabled = !running
            group.alpha = running ? 0.55 : 1
        }
        if !running {
            updateFilterTitle()
            renderSummary()
            renderDestination(organizer.volumePlan)
        }
        renderExecution()
    }

    func renderSummary() {
        summary.arrangedSubviews.forEach { $0.removeFromSuperview() }
        label(summary, String(localized: "Match Summary"), .headline, .label)
        if let status = organizer.scanState.status {
            label(summary, status.text, .body, .label)
            if let action = status.action {
                let scanning = organizer.isScanning
                button(summary, action, scanning ? "stop.circle" : "arrow.clockwise", destructive: scanning) { controller, _ in
                    if scanning { controller.organizer.cancelScan() }
                    else { controller.commitKeyword(forceReload: true) }
                }
            }
            return
        }
        guard case let .ready(fast, scanned) = organizer.scanState else { return }
        let matches = organizer.summary
        label(summary, String(format: String(localized: "%lld ready to process"), matches.executableCandidates.count), .body, .label)
        label(summary, fast ? String(localized: "Fast ID Channel") : String(localized: "Full Scan"))
        label(summary, String(format: String(localized: "Scanned %lld / Matched %lld / Excluded %lld"),
                              scanned, matches.matchedCandidates.count, matches.excludedCount))
        if matches.skippedUnavailableCount > 0 {
            label(summary, String(format: String(localized: "Skipping %lld unavailable or non-video items"),
                                  matches.skippedUnavailableCount), .footnote, .systemOrange)
        }
        if matches.truncatedWatchLaterCount > 0 {
            label(summary, String(format: String(localized: "Watch Later supports up to 100 items (%lld truncated)"),
                                  matches.truncatedWatchLaterCount), .footnote, .systemOrange)
        }
        button(summary, String(localized: "Preview & Fine-Tune Matches"), "checklist", enabled: inputsCommitted) { controller, _ in
            let model = controller.organizer
            guard controller.inputsCommitted, model.isScanReady, !model.isExecuting else { return }
            controller.view.endEditing(true)
            model.wantsDetailedPreview = true
            model.triggerScan()
            controller.presentFolderSheet(FavoriteSmartBatchPreviewController(organizer: model))
        }
    }

    func renderExecution() {
        execution.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch organizer.executionPhase {
        case .idle:
            let action = organizer.action
            let n = organizer.effectiveExecutionCount
            let format = switch action {
            case .moveToFolder: String(localized: "Move %lld Items")
            case .copyToFolder: String(localized: "Copy %lld Items")
            case .removeFromCurrent: String(localized: "Remove %lld Items")
            case .addToWatchLater: String(localized: "Add %lld Items to Watch Later")
            }
            button(execution, String(format: format, n), action.systemImage, destructive: action.requiresConfirmation,
                   enabled: inputsCommitted && organizer.canStartExecution, primary: true) { controller, sender in
                guard controller.organizer.action == action, controller.organizer.effectiveExecutionCount == n else { return }
                controller.requestExecution(sender)
            }
            execution.arrangedSubviews.last?.accessibilityIdentifier = "favoriteBatch.execute"
        case .starting:
            let progress = UIActivityIndicatorView(style: .medium)
            progress.startAnimating()
            execution.addArrangedSubview(progress)
        case let .running(done, total, target, batches, batchCount, stopping):
            let progress = UIProgressView(progressViewStyle: .default)
            progress.progress = Float(done) / Float(max(1, total))
            execution.addArrangedSubview(progress)
            label(execution, String(format: String(localized: "Processed %lld / %lld"), done, total), .headline, .label)
            label(execution, String(format: String(localized: "Batch %lld / %lld"), batches, batchCount))
            if let target { label(execution, String(format: String(localized: "Target: %@"), target)) }
            button(execution, stopping ? String(localized: "Stopping after current batch…") : String(localized: "Stop Remaining Batches"),
                   "stop.circle", destructive: true, enabled: !stopping) { controller, _ in controller.organizer.stopAfterCurrentBatch() }
        case let .finished(outcome):
            label(execution, outcome.stoppedEarly ? String(localized: "Batch Stopped Early") : String(localized: "Batch Completed"),
                  .headline, .label)
            label(execution, String(format: String(localized: "Succeeded %lld / %lld items"), outcome.completedCount, outcome.totalCount))
            if !outcome.createdFolderTitles.isEmpty {
                label(execution, String(format: String(localized: "Created folders: %@"), outcome.createdFolderTitles.joined(separator: " / ")))
            }
            button(execution, String(localized: "Done"), "checkmark", primary: true) { controller, _ in controller.close() }
            button(execution, String(localized: "Run Another Rule"), "arrow.clockwise") { controller, _ in controller.restart() }
        case let .failed(message, done, total):
            label(execution, String(localized: "Operation Failed"), .headline, .systemRed)
            label(execution, message, .body, .label)
            label(execution, String(format: String(localized: "Completed %lld / %lld before error"), done, total))
            button(execution, String(localized: "Reset"), "arrow.clockwise") { controller, _ in controller.restart() }
        }
    }

    func restart() {
        organizer.resetExecutionState()
        commitKeyword(forceReload: true)
        loadFolders()
    }

    func requestExecution(_ sender: UIButton) {
        guard inputsCommitted, organizer.canStartExecution else { return }
        view.endEditing(true)
        guard organizer.action.requiresConfirmation else { execute(); return }
        let aids = organizer.summary.executableCandidates.map(\.aid)
        let alert = UIAlertController(title: String(format: String(localized: "Remove %lld videos from this folder?"), aids.count),
                                      message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Remove from Folder"), style: .destructive) { [weak self] _ in
            guard let self, organizer.action == .removeFromCurrent, organizer.summary.executableCandidates.map(\.aid) == aids else { return }
            execute()
        })
        alert.popoverPresentationController?.sourceView = execution
        alert.popoverPresentationController?.sourceRect = sender.convert(sender.bounds, to: execution)
        present(alert, animated: true)
    }

    func execute() {
        guard !closed, inputsCommitted, organizer.canStartExecution else { return }
        keywordTask?.cancel()
        organizer.startExecution()
        render()
    }
}

@MainActor
final class FavoriteSmartBatchPreviewController: UITableViewController {
    private let organizer: FavoriteBatchOrganizerViewModel
    private var items: [FavoriteBatchCandidate] = []
    private let restore = UIBarButtonItem()

    init(organizer: FavoriteBatchOrganizerViewModel) {
        self.organizer = organizer
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Preview Matches")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.hidesBackButton = true
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.finishFolderPage()
        })
        restore.primaryAction = UIAction(title: String(localized: "Restore All")) { [weak self] _ in
            guard let self, organizer.isCurrentAccount else { return }
            organizer.clearExclusions()
            updateSelection()
        }
        tableView.register(FavoriteBatchPreviewCell.self, forCellReuseIdentifier: "match")
        tableView.estimatedRowHeight = 80
        observeScan()
    }

    private func observeScan() {
        let state = withObservationTracking {
            organizer.scanState
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeScan() }
        }
        items = organizer.summary.matchedCandidates
        if let status = state.status {
            var config = organizer.isScanning ? UIContentUnavailableConfiguration.loading() : .empty()
            config.text = status.text
            if let action = status.action {
                let scanning = organizer.isScanning
                config.button = .tinted()
                config.button.title = action
                config.buttonProperties.primaryAction = UIAction { [weak self] _ in
                    guard let self, !organizer.isScanReady, scanning == organizer.isScanning else { return }
                    if scanning { organizer.cancelScan() }
                    else { organizer.triggerScan(forceReload: true) }
                }
            }
            contentUnavailableConfiguration = config
        } else if items.isEmpty {
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "line.3.horizontal.decrease.circle")
            config.text = String(localized: "No Matching Videos")
            contentUnavailableConfiguration = config
        } else {
            contentUnavailableConfiguration = nil
        }
        tableView.reloadData()
        updateSelection()
    }

    private func updateSelection() {
        navigationItem.leftBarButtonItem = organizer.excludedResourceKeys.isEmpty ? nil : restore
        for path in tableView.indexPathsForVisibleRows ?? [] where items.indices.contains(path.row) {
            let cell = tableView.cellForRow(at: path) as? FavoriteBatchPreviewCell
            cell?.setIncluded(!organizer.excludedResourceKeys.contains(items[path.row].resourceKey))
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let dequeued = tableView.dequeueReusableCell(withIdentifier: "match", for: indexPath)
        guard let cell = dequeued as? FavoriteBatchPreviewCell, items.indices.contains(indexPath.row) else { return dequeued }
        let item = items[indexPath.row]
        cell.configure(item, included: !organizer.excludedResourceKeys.contains(item.resourceKey))
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard organizer.isCurrentAccount, organizer.isScanReady, !organizer.isExecuting, items.indices.contains(indexPath.row) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        organizer.toggleExclusion(for: items[indexPath.row].resourceKey)
        updateSelection()
    }
}

private final class FavoriteBatchPreviewCell: UITableViewCell {
    private let check = UIImageView()
    private let cover = UIKitCoverBoxView()
    private let name = UILabel()
    private let meta = UILabel()
    private let size = CGSize(width: 92, height: 52)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        check.contentMode = .scaleAspectFit
        cover.layer.cornerRadius = 6
        cover.clipsToBounds = true
        name.font = .preferredFont(forTextStyle: .subheadline)
        name.adjustsFontForContentSizeCategory = true
        name.numberOfLines = 2
        meta.font = .preferredFont(forTextStyle: .caption1)
        meta.adjustsFontForContentSizeCategory = true
        meta.numberOfLines = 0
        let text = UIStackView(arrangedSubviews: [name, meta])
        text.axis = .vertical
        text.spacing = 4
        let row = UIStackView(arrangedSubviews: [check, cover, text])
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        let width = cover.widthAnchor.constraint(equalToConstant: size.width)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            check.widthAnchor.constraint(equalToConstant: 22), width, cover.heightAnchor.constraint(equalToConstant: size.height),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor), row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor), row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        cover.resetCover()
    }

    func configure(_ item: FavoriteBatchCandidate, included: Bool) {
        name.text = item.title ?? item.bvid ?? "av\(item.aid)"
        var details: [String] = []
        if let upper = item.upperName, !upper.isEmpty { details.append(upper) }
        if let duration = item.duration, duration > 0 { details.append(FormatUtils.duration(duration)) }
        if item.isKnownUnavailable { details.append(String(localized: "Unavailable")) }
        meta.text = details.joined(separator: " / ")
        meta.textColor = item.isKnownUnavailable ? .systemOrange : .secondaryLabel
        meta.isHidden = details.isEmpty
        accessibilityLabel = ([name.text ?? ""] + details).joined(separator: ", ")
        if let url = item.cover, !url.isEmpty {
            cover.isHidden = false
            cover.alpha = item.isKnownUnavailable ? 0.55 : 1
            cover.setCover(request: UIKitCoverPipeline.request(
                urlString: url.httpsURL, drawnBox: size, requestsServerCrop: true,
                scale: UIKitCoverPipeline.resolvedDisplayScale(for: self)
            ))
        } else {
            cover.resetCover()
            cover.isHidden = true
        }
        setIncluded(included)
    }

    func setIncluded(_ included: Bool) {
        check.image = UIImage(systemName: included ? "checkmark.circle.fill" : "circle")
        check.tintColor = included ? .biliAccent : .secondaryLabel
        name.textColor = included ? .label : .secondaryLabel
        accessibilityTraits = included ? [.button, .selected] : .button
    }
}
