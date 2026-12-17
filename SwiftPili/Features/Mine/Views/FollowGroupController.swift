import Observation
import UIKit

@MainActor
final class FollowGroupController: UITableViewController {
    enum Row {
        case group(RelationTag), create, empty
    }

    private let model: FollowingListViewModel
    private let editor: FollowGroupEditor?
    private let username: String?
    private let close: (Bool) -> Void
    private var sections: [[Row]] = []
    private var load: Task<Void, Never>?
    private var retired = false
    private let save = UIBarButtonItem()
    private let spinner = UIActivityIndicatorView(style: .medium)

    init(model: FollowingListViewModel, user: FollowingListViewModel.FollowingItem?, close: @escaping (Bool) -> Void) {
        self.model = model
        self.close = close
        username = user?.uname
        editor = user.map { FollowGroupEditor(mid: $0.mid, tags: model.tags) }
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "group")
        if let editor {
            title = String(localized: "Set Group")
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
                self?.close(false)
            })
            save.primaryAction = UIAction(title: String(localized: "Save")) { [weak self] _ in
                editor.save { [weak self] in self?.close(true) }
            }
            save.style = .done
        } else {
            title = String(localized: "Manage Groups")
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.close(false)
            })
        }
        observe()
        startLoad()
    }

    private func startLoad() {
        load?.cancel()
        load = Task { [editor, model] in
            if let editor { await editor.load() }
            else if model.tags.isEmpty { await model.loadTags() }
        }
    }

    func tearDown() {
        retired = true
        load?.cancel()
        editor?.retire()
    }

    static func managementRows(custom: [RelationTag], builtIn: [RelationTag]) -> [[Row]] {
        var sections: [[Row]] = [(custom.isEmpty ? [.empty] : custom.map(Row.group)) + [.create]]
        if !builtIn.isEmpty { sections.append(builtIn.map(Row.group)) }
        return sections
    }

    private func observe() {
        guard !retired else { return }
        withObservationTracking {
            guard model.supportsGroups, editor?.isCurrentSource != false else {
                Task { @MainActor [weak self] in self?.close(false) }
                return
            }
            if let editor {
                save.isEnabled = editor.canEdit
                navigationItem.rightBarButtonItem = editor.isSaving ? UIBarButtonItem(customView: spinner) : save
                editor.isSaving ? spinner.startAnimating() : spinner.stopAnimating()
                if editor.loaded {
                    contentUnavailableConfiguration = nil
                    sections = [editor.allTags.map(Row.group) + [.create]]
                    _ = editor.selection
                } else {
                    sections = []
                    let state: LibraryPageState = editor.isLoading || !editor.attempted ? .loading : .failure(editor.loadError ?? "")
                    contentUnavailableConfiguration = state.configuration(traits: traitCollection) { [weak self] in self?.startLoad() }
                }
                if let error = editor.actionError {
                    FollowGroupPrompt.failure(error, from: self, clear: editor.clearActionError)
                }
            } else {
                sections = Self.managementRows(custom: model.customTags, builtIn: model.builtInTags)
                navigationItem.leftBarButtonItem = model.isMutatingGroup ? UIBarButtonItem(customView: spinner) : nil
                model.isMutatingGroup ? spinner.startAnimating() : spinner.stopAnimating()
                if let error = model.groupActionError {
                    FollowGroupPrompt.failure(error, from: self, clear: model.clearGroupActionError)
                }
            }
            tableView.reloadData()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].count }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        username ?? (section == 0 ? String(localized: "Custom Groups") : String(localized: "Built-in Groups"))
    }

    private var canEdit: Bool { editor?.canEdit ?? (model.supportsGroups && !model.isMutatingGroup) }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "group", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.textProperties.numberOfLines = 0
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.accessibilityTraits.remove(.selected)
        cell.isUserInteractionEnabled = canEdit
        cell.selectionStyle = .none
        switch sections[indexPath.section][indexPath.row] {
        case .create:
            content.text = String(localized: "New Group")
            content.image = UIImage(systemName: "folder.badge.plus")
            content.textProperties.color = canEdit ? .biliAccent : .tertiaryLabel
            cell.selectionStyle = .default
        case .empty:
            content.text = String(localized: "No custom groups yet")
            content.textProperties.color = .secondaryLabel
        case .group(let tag):
            content.text = FollowingListViewModel.tagDisplayName(tag)
            content.image = UIImage(systemName: tag.tagid == -10 ? "star.fill" : "folder")
            content.imageProperties.tintColor = tag.tagid == -10 ? .systemYellow : .secondaryLabel
            if let editor {
                cell.selectionStyle = .default
                let selected = editor.selection.contains(tag.tagid)
                let check = UIImageView(image: UIImage(systemName: selected ? "checkmark.circle.fill" : "circle"))
                check.tintColor = selected ? .biliAccent : .quaternaryLabel
                cell.accessoryView = check
                if selected { cell.accessibilityTraits.insert(.selected) }
            } else {
                content.secondaryText = tag.count.map(String.init)
                if FollowingListViewModel.isCustomGroup(tag) { cell.accessoryView = controls(tag) }
                else { content.textProperties.color = .secondaryLabel }
            }
        }
        cell.contentConfiguration = content
        return cell
    }

    private func controls(_ tag: RelationTag) -> UIView {
        let stack = UIStackView(frame: CGRect(x: 0, y: 0, width: 88, height: 44))
        stack.distribution = .fillEqually
        for deleting in [false, true] {
            let button = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: deleting ? "trash" : "pencil")) { [weak self] _ in
                self?.edit(tag, deleting: deleting)
            })
            button.isEnabled = canEdit
            button.accessibilityLabel = deleting ? String(localized: "Delete Group") : String(localized: "Rename Group")
            button.tintColor = deleting ? .systemRed : .biliAccent
            stack.addArrangedSubview(button)
        }
        return stack
    }

    private func edit(_ tag: RelationTag, deleting: Bool) {
        guard canEdit, !retired, model.customTags.contains(where: { $0.tagid == tag.tagid }) else { return }
        if deleting { FollowGroupPrompt.delete(tag, model: model, from: self) }
        else { FollowGroupPrompt.edit(tag, model: model, from: self) }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard canEdit, !retired else { return }
        switch sections[indexPath.section][indexPath.row] {
        case .create:
            if let editor { FollowGroupPrompt.name(nil, from: self, submit: editor.createGroup(named:)) }
            else { FollowGroupPrompt.edit(nil, model: model, from: self) }
        case .group(let tag): editor?.toggle(tag.tagid)
        case .empty: break
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard editor == nil, canEdit, case .group(let tag) = sections[indexPath.section][indexPath.row],
              FollowingListViewModel.isCustomGroup(tag) else { return nil }
        let actions = [true, false].map { deleting in
            let action = UIContextualAction(style: deleting ? .destructive : .normal,
                title: deleting ? String(localized: "Delete Group") : String(localized: "Rename Group")) { [weak self] _, _, done in
                    done(false)
                    self?.edit(tag, deleting: deleting)
                }
            action.image = UIImage(systemName: deleting ? "trash" : "pencil")
            if !deleting { action.backgroundColor = .biliAccent }
            return action
        }
        let config = UISwipeActionsConfiguration(actions: actions)
        config.performsFirstActionWithFullSwipe = false
        return config
    }
}
