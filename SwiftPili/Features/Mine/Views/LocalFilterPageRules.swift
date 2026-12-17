import UIKit

@MainActor
final class LocalFilterPageRules: LocalFilterPageController, UITextFieldDelegate {
    enum Entry: Equatable {
        case up(BlockedUPEntry), video(BlockedVideoEntry), keyword(KeywordFilterRule)
    }

    let route: LocalFilterPageRoute
    var openUP: ((Int) -> Void)?
    var openVideo: ((VideoRouteTarget) -> Void)?
    private var addRequest: Int
    private(set) var entries: [Entry] = []
    private let inputCell = UITableViewCell(style: .default, reuseIdentifier: nil)
    let field = UITextField()
    let add = UIButton(type: .system)
    private(set) var regex = false
    private(set) var validationError: String?
    private var editsKeywords: Bool { route == .title || route == .comment }
    private var entrySection: Int { editsKeywords ? 1 : 0 }
    private var pattern: String { (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    init(route: LocalFilterPageRoute, addRequest: Int = 0, store: LocalContentFilterStore = .shared,
         undoCenter: ContentFilterUndoToastCenter = .shared) {
        self.route = route
        self.addRequest = addRequest
        super.init(store: store, undoCenter: undoCenter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(LocalFilterPageCell.self, forCellReuseIdentifier: "entry")
        if editsKeywords {
            configureInput()
            entries = currentEntries()
            tableView.reloadData()
        } else {
            reloadRules()
        }
    }

    private func configureInput() {
        inputCell.selectionStyle = .none
        inputCell.backgroundColor = .secondarySystemGroupedBackground
        field.placeholder = route == .title ? String(localized: "Add video title keyword or regex")
            : String(localized: "Add comment keyword or regex")
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.delegate = self
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(self, action: #selector(validateDraft), for: .editingChanged)
        add.setTitle(String(localized: "Add"), for: .normal)
        add.titleLabel?.font = .preferredFont(forTextStyle: .body)
        add.titleLabel?.adjustsFontForContentSizeCategory = true
        add.setContentHuggingPriority(.required, for: .horizontal)
        add.isEnabled = false
        add.addTarget(self, action: #selector(submit), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [field, add])
        stack.spacing = AppSpacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        inputCell.contentView.addSubview(stack)
        let margins = inputCell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: inputCell.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: inputCell.contentView.bottomAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    private func currentEntries() -> [Entry] {
        switch route {
        case .ups: store.blockedUPs.map(Entry.up)
        case .videos: store.blockedVideos.map(Entry.video)
        case .title: store.titleKeywords.map(Entry.keyword)
        case .comment: store.commentKeywords.map(Entry.keyword)
        default: []
        }
    }

    override func reloadRules() {
        let next = currentEntries()
        let changed = next != entries
        entries = next
        if editsKeywords {
            // Section zero owns the active text field, including any uncommitted IME composition.
            if changed { tableView.reloadSections(IndexSet(integer: entrySection), with: .none) }
            return
        }
        if entries.isEmpty {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.background = .clear()
            empty.text = route == .ups ? String(localized: "No Locally Blocked UPs")
                : String(localized: "No Locally Blocked Videos")
            empty.image = UIImage(systemName: route == .ups ? "person.slash" : "eye.slash")
            showFeedback(empty)
        } else {
            showFeedback(nil)
        }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { entrySection + 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == entrySection ? entries.count : (validationError == nil ? 2 : 3)
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 && !entries.isEmpty ? String(localized: "Saved Rules") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        guard path.section == entrySection else { return editorRow(path.row) }
        guard let cell = tableView.dequeueReusableCell(withIdentifier: "entry", for: path) as? LocalFilterPageCell else {
            preconditionFailure("Unexpected local filter cell registration")
        }
        let entry = entries[path.row]
        switch entry {
        case .up(let up): cell.configure(up) { [weak self] in self?.remove(entry) }
        case .video(let video): cell.configure(video) { [weak self] in self?.remove(entry) }
        case .keyword(let rule):
            let control = toggle(rule.pattern, value: rule.isEnabled) { [weak self] enabled in
                guard let self, self.entries.contains(entry) else { return }
                if self.route == .title { self.store.toggleTitleKeyword(id: rule.id, isEnabled: enabled) }
                else { self.store.toggleCommentKeyword(id: rule.id, isEnabled: enabled) }
            }
            cell.configure(rule, control: control)
        }
        return cell
    }

    private func editorRow(_ row: Int) -> UITableViewCell {
        if row == 0 { return inputCell }
        if row == 1 {
            let label = String(localized: "Regular Expression")
            let cell = valueCell(label)
            cell.selectionStyle = .none
            cell.accessoryView = toggle(label, value: regex) { [weak self] value in
                self?.regex = value
                self?.validateDraft()
            }
            return cell
        }
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        cell.backgroundColor = .secondarySystemGroupedBackground
        var config = UIListContentConfiguration.cell()
        config.image = UIImage(systemName: "exclamationmark.triangle.fill")
        config.imageProperties.tintColor = .systemRed
        config.text = validationError
        config.textProperties.font = .preferredFont(forTextStyle: .caption1)
        config.textProperties.color = .systemRed
        config.textProperties.numberOfLines = 0
        cell.contentConfiguration = config
        return cell
    }

    @objc private func validateDraft() {
        let old = validationError
        validationError = regex ? LocalContentFilterStore.validateRegex(pattern) : nil
        add.isEnabled = !pattern.isEmpty && validationError == nil && field.markedTextRange == nil
        guard old != validationError else { return }
        let path = IndexPath(row: 2, section: 0)
        UIView.performWithoutAnimation {
            if old == nil { tableView.insertRows(at: [path], with: .none) }
            else if validationError == nil { tableView.deleteRows(at: [path], with: .none) }
            else { tableView.reloadRows(at: [path], with: .none) }
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField.markedTextRange == nil else { return false }
        submit()
        textField.resignFirstResponder()
        return false
    }

    @objc private func submit() {
        guard !retired, editsKeywords, field.markedTextRange == nil, !pattern.isEmpty,
              !regex || LocalContentFilterStore.validateRegex(pattern) == nil else { return }
        if route == .title { store.addTitleKeyword(pattern, isRegex: regex) }
        else { store.addCommentKeyword(pattern, isRegex: regex) }
        field.text = ""
        validateDraft()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        guard !retired, path.section == entrySection, entries.indices.contains(path.row) else { return }
        switch entries[path.row] {
        case .up(let up): openUP?(up.mid)
        case .video(let video):
            if let target = VideoRouteTarget.make(bvid: video.bvid, aid: video.aid, title: video.title,
                                                  ownerName: video.ownerName ?? "") { openVideo?(target) }
        case .keyword: break
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath)
        -> UISwipeActionsConfiguration? {
        guard path.section == entrySection, entries.indices.contains(path.row) else { return nil }
        let entry = entries[path.row]
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
            done(self?.remove(entry) == true)
        }
        delete.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [delete])
    }

    @discardableResult
    func remove(_ entry: Entry) -> Bool {
        guard !retired, entries.contains(entry) else { return false }
        var ups: [BlockedUPEntry] = [], videos: [BlockedVideoEntry] = [], keywords: [KeywordFilterRule] = []
        var message = String(localized: "Removed")
        switch entry {
        case .up(let up):
            store.unblockUP(mid: up.mid)
            ups = [up]
            message = String(format: String(localized: "Unblocked UP \"%@\" locally"), up.name)
        case .video(let video):
            store.unblockVideo(id: video.id)
            videos = [video]
        case .keyword(let rule):
            if route == .title { store.removeTitleKeyword(id: rule.id) }
            else { store.removeCommentKeyword(id: rule.id) }
            keywords = [rule]
        }
        let removed = LocalContentFilterBackup(isEnabled: store.isEnabled, collapseFilteredComments: store.collapseFilteredComments,
            blockedUPs: ups, blockedVideos: videos, titleKeywords: route == .title ? keywords : [],
            commentKeywords: route == .comment ? keywords : [])
        offerUndo(removed, message: message, symbol: route == .ups ? "person.crop.circle.badge.checkmark" : "trash")
        return true
    }

    func handleAddRequest(_ request: Int) {
        guard !retired, route == .ups, request != addRequest else { return }
        addRequest = request
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        let dialog = UIAlertController(title: String(localized: "Add UP by UID"), message: nil, preferredStyle: .alert)
        dialog.addTextField { field in
            field.placeholder = String(localized: "UID (numbers)")
            field.keyboardType = .numberPad
        }
        dialog.addTextField { $0.placeholder = String(localized: "Display name (optional)") }
        dialog.addAction(UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak dialog] _ in
            guard let fields = dialog?.textFields else { return }
            self?.addUP(uid: fields[0].text ?? "", name: fields[1].text ?? "")
        })
        dialog.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert = dialog
        present(dialog, animated: true)
    }

    func addUP(uid: String, name: String) {
        guard !retired, route == .ups, let mid = Int(uid.trimmingCharacters(in: .whitespacesAndNewlines)), mid > 0 else { return }
        store.blockUP(mid: mid, name: name)
    }

    override func tearDown() {
        super.tearDown()
        openUP = nil
        openVideo = nil
        field.resignFirstResponder()
    }
}
