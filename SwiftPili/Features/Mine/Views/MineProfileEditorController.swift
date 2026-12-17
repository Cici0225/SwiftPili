import PhotosUI
import UIKit

@MainActor
final class MineProfileEditorController: UITableViewController, UITextViewDelegate {
    enum Change: Equatable {
        case username(String), bio(String), avatar(Data)

        var success: String {
            switch self {
            case .username: String(localized: "Username updated — 6 coins deducted")
            case .bio: String(localized: "Bio updated")
            case .avatar: String(localized: "Avatar submitted — it may take a while to pass review")
            }
        }
    }

    private var user: UserInfo
    var mid: Int { user.mid }
    private let isCurrent: @MainActor () -> Bool
    private let save: @MainActor (Change) async throws -> Void
    private let notices: AppNoticeCenter?
    private var active = true
    private var picker: CommentPhotoPickerSession?
    private var reading: Task<Void, Never>?
    private var renameID: UUID?
    private var submittedName: String?
    private var cropID: UUID?
    private let avatar = UIKitMessageAvatarView(size: 64)
    private let localAvatar = UIImageView()
    private let changeAvatar = UIButton(type: .system)
    private let saveName = UIButton(type: .system)
    private let saveBio = UIButton(type: .system)
    private let name = UITextField()
    private let bio = UITextView()
    private let placeholder = UILabel()
    private lazy var bioHeight = bio.heightAnchor.constraint(equalToConstant: 44)
    private var rows: [[UITableViewCell]] = []
    var onDone: (() -> Void)?

    convenience init(user: UserInfo, model: MineViewModel) {
        let account = BlocklistManager.AccountSource.capture()
        self.init(user: user, notices: nil, isCurrent: {
            account?.mid == String(user.mid) && account == BlocklistManager.AccountSource.capture()
                && model.userInfo?.mid == user.mid
        }, save: { change in
            switch change {
            case .username(let value): try await model.updateUsername(value)
            case .bio(let value): try await model.updateSignature(value)
            case .avatar(let data): try await model.updateAvatar(jpegData: data)
            }
        })
    }

    init(user: UserInfo, notices: AppNoticeCenter?, isCurrent: @escaping @MainActor () -> Bool,
         save: @escaping @MainActor (Change) async throws -> Void) {
        self.user = user
        self.notices = notices
        self.isCurrent = isCurrent
        self.save = save
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Edit Profile")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Done"), style: .done, target: self, action: #selector(done))
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = false
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 48

        avatar.configure(urlString: user.face, onTap: nil)
        localAvatar.frame = avatar.bounds
        localAvatar.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        localAvatar.contentMode = .scaleAspectFill
        avatar.addSubview(localAvatar)
        configure(changeAvatar, title: String(localized: "Change Avatar"), style: .subheadline) { [weak self] in
            self?.pickAvatar()
        }
        let avatarRow = UIStackView(arrangedSubviews: [avatar, changeAvatar])
        avatarRow.spacing = 14
        avatarRow.alignment = .center
        avatarRow.isLayoutMarginsRelativeArrangement = true
        avatarRow.directionalLayoutMargins = .init(top: 2, leading: 0, bottom: 2, trailing: 0)

        name.placeholder = String(localized: "Username")
        name.accessibilityLabel = name.placeholder
        name.font = .preferredFont(forTextStyle: .body)
        name.adjustsFontForContentSizeCategory = true
        name.text = user.name
        name.addAction(UIAction { [weak self] _ in self?.refreshButtons() }, for: .editingChanged)
        configure(saveName, title: String(localized: "Save")) { [weak self] in self?.confirmRename() }

        bio.font = .preferredFont(forTextStyle: .body)
        bio.adjustsFontForContentSizeCategory = true
        bio.text = user.sign ?? ""
        bio.backgroundColor = .clear
        bio.textContainerInset = .zero
        bio.textContainer.lineFragmentPadding = 0
        bio.delegate = self
        placeholder.text = String(localized: "Bio")
        placeholder.textColor = .placeholderText
        placeholder.font = bio.font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.isHidden = !bio.text.isEmpty
        placeholder.isAccessibilityElement = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        bio.accessibilityLabel = placeholder.text
        bio.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: bio.frameLayoutGuide.topAnchor),
            placeholder.leadingAnchor.constraint(equalTo: bio.frameLayoutGuide.leadingAnchor), bioHeight,
        ])
        configure(saveBio, title: String(localized: "Save")) { [weak self] in self?.submitBio() }

        func cell(_ content: UIView) -> UITableViewCell {
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.installMineContent(content)
            return cell
        }
        rows = [[cell(avatarRow)], [cell(name), cell(saveName)], [cell(bio), cell(saveBio)]]
        refreshButtons()
    }

    private func configure(_ button: UIButton, title: String, style: UIFont.TextStyle = .body,
                           action: @escaping () -> Void) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.contentInsets = .zero
        config.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = .preferredFont(forTextStyle: style)
            return attributes
        }
        button.configuration = config
        button.contentHorizontalAlignment = .leading
        button.accessibilityLabel = title
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows[section].count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: String(localized: "Avatar")
        case 1: String(localized: "Username")
        case 2: String(localized: "Bio")
        default: nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        rows[indexPath.section][indexPath.row]
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The table already applies the horizontal safe area via adjustedContentInset.
        let inset = max(0, (view.safeAreaLayoutGuide.layoutFrame.width - ReadableWidth.form) / 2)
        if tableView.contentInset.left != inset {
            tableView.contentInset.left = inset
            tableView.contentInset.right = inset
        }
        resizeBio()
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !bio.text.isEmpty
        resizeBio()
        refreshButtons()
    }

    private func resizeBio() {
        guard bio.bounds.width > 0, let font = bio.font else { return }
        let height = bio.sizeThatFits(CGSize(width: bio.bounds.width, height: .greatestFiniteMagnitude)).height
        let limit = ceil(font.lineHeight * 5)
        let next = min(limit, max(ceil(font.lineHeight * 2), ceil(height)))
        if bio.isScrollEnabled != (height > limit) { bio.isScrollEnabled = height > limit }
        guard next != bioHeight.constant else { return }
        bioHeight.constant = next
        tableView.performBatchUpdates(nil)
    }

    func update(user: UserInfo) {
        guard active, self.user.mid == user.mid else { return }
        navigationController?.view.tintColor = AccentStore.shared.contentTint == nil ? nil : .biliAccent
        viewIfLoaded?.tintColor = .biliAccent
        if isViewLoaded, self.user.face != user.face, localAvatar.image == nil {
            avatar.configure(urlString: user.face, onTap: nil)
        }
        // A refresh after one save must not overwrite edits in the other field.
        if user.name != self.user.name { submittedName = nil }
        self.user = user
        if isViewLoaded { refreshButtons() }
    }

    // Keep feedback in the form without reloading the fields or losing first responder.
    private func feedback(_ text: String? = nil, style: ToastMessage.Style = .error) {
        let section = IndexSet(integer: 3)
        guard let text else {
            if rows.count > 3 {
                rows.removeLast()
                if view.window == nil { tableView.reloadData() }
                else { tableView.deleteSections(section, with: .none) }
            }
            return
        }
        notices?.show(text, style: style)
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var config = cell.defaultContentConfiguration()
        config.text = text
        config.textProperties.font = .preferredFont(forTextStyle: .caption1)
        config.textProperties.numberOfLines = 0
        if style == .success {
            config.image = UIImage(systemName: "checkmark.circle.fill")
            config.imageProperties.tintColor = .systemGreen
        } else {
            config.textProperties.color = .systemRed
        }
        cell.contentConfiguration = config
        let inserting = rows.count == 3
        if inserting { rows.append([cell]) } else { rows[3] = [cell] }
        if view.window == nil { tableView.reloadData() }
        else if inserting { tableView.insertSections(section, with: .none) }
        else { tableView.reloadSections(section, with: .none) }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private var trimmedName: String { (name.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canEdit: Bool { active && isCurrent() }

    private func refreshButtons() {
        let enabled = canEdit
        saveName.isEnabled = enabled && saveName.configuration?.showsActivityIndicator != true
            && !trimmedName.isEmpty && trimmedName != user.name && trimmedName != submittedName
        saveBio.isEnabled = enabled && saveBio.configuration?.showsActivityIndicator != true && bio.text != (user.sign ?? "")
        changeAvatar.isEnabled = enabled && reading == nil && changeAvatar.configuration?.showsActivityIndicator != true
    }

    private func confirmRename() {
        guard canEdit, saveName.isEnabled, presentedViewController == nil else { return }
        present(renameDialog(), animated: true)
    }

    func renameDialog() -> UIAlertController {
        let id = UUID()
        renameID = id
        let value = trimmedName
        let dialog = UIAlertController(title: String(localized: "Renaming costs 6 coins. Continue?"),
                                       message: nil, preferredStyle: .actionSheet)
        dialog.addAction(UIAlertAction(title: String(localized: "Rename (6 coins)"), style: .default) { [weak self] _ in
            guard let self, renameID == id else { return }
            renameID = nil
            submitConfirmedName(value)
        })
        dialog.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in
            if self?.renameID == id { self?.renameID = nil }
        })
        dialog.popoverPresentationController?.sourceView = saveName
        dialog.popoverPresentationController?.sourceRect = saveName.bounds
        return dialog
    }

    @discardableResult
    func submitConfirmedName(_ value: String) -> Task<Void, Never>? {
        guard trimmedName == value, !value.isEmpty, value != user.name, value != submittedName else { return nil }
        return submit(.username(value), button: saveName)
    }

    @discardableResult
    func submitBio() -> Task<Void, Never>? {
        submit(.bio(bio.text.trimmingCharacters(in: .whitespacesAndNewlines)), button: saveBio)
    }

    @discardableResult
    private func submit(_ change: Change, button: UIButton, preview: UIImage? = nil) -> Task<Void, Never>? {
        guard canEdit, button.isEnabled else { return nil }
        feedback()
        let title = button.configuration?.title
        button.configuration?.title = nil
        button.configuration?.showsActivityIndicator = true
        refreshButtons()
        // A confirmed save can finish after Done, but must never migrate to a new login.
        return Task { @MainActor [weak self, weak button, isCurrent, save, notices] in
            @MainActor func report(_ text: String, style: ToastMessage.Style) {
                if let self, self.active {
                    self.feedback(text, style: style)
                } else {
                    (notices ?? .shared).show(text, style: style)
                }
            }
            defer {
                if let self, self.active {
                    button?.configuration?.showsActivityIndicator = false
                    button?.configuration?.title = title
                    self.refreshButtons()
                }
            }
            guard isCurrent() else { return }
            do {
                try await save(change)
                guard isCurrent() else { return }
                // The paid rename may succeed even when the subsequent profile refresh fails.
                if case .username(let value) = change, let self, self.active { self.submittedName = value }
                if let preview, let self, self.active {
                    self.avatar.cancelLoad()
                    self.localAvatar.image = preview
                }
                report(change.success, style: .success)
            } catch {
                guard isCurrent(), !BiliAPIRetryPolicy.isCancellation(error),
                      (error as? BiliError)?.isCancellation != true else { return }
                report(error.localizedDescription, style: .error)
            }
        }
    }

    private func pickAvatar() {
        guard canEdit, changeAvatar.isEnabled, presentedViewController == nil, view.window != nil else { return }
        view.endEditing(true)
        let session = CommentPhotoPickerSession(selectionLimit: 1)
        picker = session
        session.present(from: self) { [weak self, weak session] results in
            guard let self, let session, picker === session else { return }
            picker = nil
            guard canEdit, let result = results.first else { return }
            let provider = CommentUploadImage.SendableProvider(result.itemProvider)
            reading = Task { [weak self] in
                let data = try? await CommentUploadImage.read(provider)
                guard let self, !Task.isCancelled else { return }
                reading = nil
                refreshButtons()
                guard canEdit else { return }
                guard let data, let image = UIImage(data: data) else {
                    feedback(String(localized: "Could not read the selected image"))
                    return
                }
                showCrop(image)
            }
            refreshButtons()
        }
    }

    private func showCrop(_ image: UIImage) {
        guard view.window != nil, presentedViewController == nil else { return }
        let id = UUID()
        cropID = id
        let crop = MineProfileCropController(image: image) { [weak self] image in
            guard let self, cropID == id else { return }
            cropID = nil
            upload(image)
        }
        let nav = UINavigationController(rootViewController: crop)
        nav.overrideUserInterfaceStyle = .dark
        nav.view.tintColor = view.tintColor
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    @discardableResult
    func upload(_ image: UIImage) -> Task<Void, Never>? {
        guard canEdit, changeAvatar.isEnabled else { return nil }
        let capped = image.preparingThumbnail(of: CGSize(width: 1024, height: 1024)) ?? image
        guard let data = capped.jpegData(compressionQuality: 0.9) else {
            feedback(String(localized: "Could not read the selected image"))
            return nil
        }
        return submit(.avatar(data), button: changeAvatar, preview: capped)
    }

    @objc private func done() {
        let finish = onDone
        tearDown()
        finish?()
    }

    func tearDown() {
        guard active else { return }
        active = false
        navigationItem.rightBarButtonItem?.isEnabled = false
        onDone = nil
        renameID = nil
        cropID = nil
        picker?.cancel()
        picker = nil
        reading?.cancel()
        reading = nil
        avatar.cancelLoad()
        if isViewLoaded { refreshButtons() }
    }
}
