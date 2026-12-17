import UIKit

@MainActor
enum FollowGroupPrompt {
    static func name(_ tag: RelationTag?, from host: UIViewController, submit: @escaping (String) -> Void) {
        let alert = UIAlertController(title: tag == nil ? String(localized: "New Group") : String(localized: "Rename Group"),
                                      message: nil, preferredStyle: .alert)
        let save = UIAlertAction(title: tag == nil ? String(localized: "Create") : String(localized: "Save"),
                                 style: .default) { [weak alert] _ in
            guard let name = FollowingListViewModel.normalizedGroupName(alert?.textFields?.first?.text ?? "") else { return }
            submit(name)
        }
        alert.addTextField { field in
            field.placeholder = String(localized: "Group Name")
            field.text = tag?.name
            save.isEnabled = FollowingListViewModel.normalizedGroupName(field.text ?? "") != nil
            field.addAction(UIAction { [weak field] _ in
                save.isEnabled = FollowingListViewModel.normalizedGroupName(field?.text ?? "") != nil
            }, for: .editingChanged)
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(save)
        alert.preferredAction = save
        host.present(alert, animated: true)
    }

    static func edit(_ tag: RelationTag?, model: FollowingListViewModel, from host: UIViewController) {
        guard model.supportsGroups, !model.isMutatingGroup else { return }
        name(tag, from: host) { name in
            Task {
                if let tag { await model.renameGroup(tagID: tag.tagid, name: name) }
                else { await model.createGroup(name: name) }
            }
        }
    }

    static func delete(_ tag: RelationTag, model: FollowingListViewModel, from host: UIViewController) {
        guard model.supportsGroups, !model.isMutatingGroup, FollowingListViewModel.isCustomGroup(tag) else { return }
        let title = String(format: String(localized: "Delete “%@”?"), FollowingListViewModel.tagDisplayName(tag))
        let alert = UIAlertController(title: title, message: String(localized: "Members in this group will remain followed."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete Group"), style: .destructive) { _ in
            Task { await model.deleteGroup(tagID: tag.tagid) }
        })
        host.present(alert, animated: true)
    }

    static func menu(_ id: Int, model: FollowingListViewModel, from host: UIViewController) -> UIMenu {
        UIMenu(children: [
            UIAction(title: String(localized: "Rename Group"), image: UIImage(systemName: "pencil")) { [weak host] _ in
                guard let host, let tag = model.tags.first(where: { $0.tagid == id }) else { return }
                edit(tag, model: model, from: host)
            },
            UIAction(title: String(localized: "Delete Group"), image: UIImage(systemName: "trash"),
                     attributes: .destructive) { [weak host] _ in
                guard let host, let tag = model.tags.first(where: { $0.tagid == id }) else { return }
                delete(tag, model: model, from: host)
            },
        ])
    }

    static func failure(_ message: String, from host: UIViewController, clear: @escaping () -> Void) {
        guard host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Operation Failed"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { _ in clear() })
        host.present(alert, animated: true)
    }
}
