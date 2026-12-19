import Observation
import UIKit

@MainActor
protocol AccountSwitcherStore: AnyObject {
    var accounts: [StoredAccount] { get }
    var activeMid: String? { get }
    func switchTo(_ mid: String)
    func remove(_ mid: String)
}

extension AccountManager: AccountSwitcherStore {}

final class AccountSwitcherController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    let tableView = UITableView(frame: .zero, style: .insetGrouped)

    struct Row {
        let mid: String
        let title: String
        let subtitle: String?
        let avatar: String?
        let expired: Bool
        let active: Bool

        init(_ account: StoredAccount, activeMid: String?) {
            mid = account.mid
            avatar = account.avatarURL
            active = account.mid == activeMid
            expired = account.sessionExpired == true
            let uid = "UID \(account.mid)"
            title = account.name.isEmpty ? uid : account.name
            subtitle = expired ? String(localized: "Session expired — log in again") : (account.name.isEmpty ? nil : uid)
        }
    }

    var onSwitch: (() -> Void)?
    private let store: any AccountSwitcherStore
    private let makeLogin: () -> LoginPageController
    private weak var login: LoginPageController?
    private(set) var rows: [Row] = []
    private var tornDown = false

    init(store: any AccountSwitcherStore,
         makeLogin: @escaping () -> LoginPageController = { LoginPageController(pushed: true) }) {
        self.store = store
        self.makeLogin = makeLogin
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Accounts")
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        additionalSafeAreaInsets.bottom = SettingsScaffoldingMetrics.bottomClearance(for: traitCollection)
        view.backgroundColor = .systemGroupedBackground
        let column = LoginForm.column(in: view)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            tableView.topAnchor.constraint(equalTo: column.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: column.bottomAnchor),
        ])
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(AccountSwitcherCell.self, forCellReuseIdentifier: "account")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "add")
        observe()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let next = SettingsScaffoldingMetrics.bottomClearance(for: traitCollection)
        if additionalSafeAreaInsets.bottom != next {
            additionalSafeAreaInsets.bottom = next
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installTitle()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        installTitle()
    }

    private func installTitle() {
        guard !tornDown, let owner = libraryNavigationOwner,
              owner.navigationController?.topViewController === owner else { return }
        owner.navigationItem.title = title
        owner.navigationItem.largeTitleDisplayMode = .never
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { tearDown() }
    }

    private func observe() {
        guard !tornDown else { return }
        withObservationTracking {
            tableView.tintColor = .biliAccent
            let activeMid = store.activeMid
            rows = store.accounts.map { Row($0, activeMid: activeMid) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        tableView.reloadData()
    }

    func tearDown() {
        guard !tornDown else { return }
        tornDown = true
        onSwitch = nil
        login?.tearDown()
        login = nil
    }

    private var canInteract: Bool {
        guard !tornDown, !isBeingDismissed, !isMovingFromParent else { return false }
        guard let owner = libraryNavigationOwner else { return navigationController == nil }
        guard let nav = owner.navigationController else { return false }
        return nav.topViewController === owner && nav.transitionCoordinator == nil
            && nav.presentedViewController == nil && !nav.isBeingDismissed
    }

    private func addAccount() {
        guard let owner = libraryNavigationOwner, let nav = owner.navigationController else { return }
        let page = makeLogin()
        login = page
        page.onLogin = { [weak self, weak page, weak owner, weak nav] in
            guard let self, !tornDown, let page, login === page,
                  let owner, owner === libraryNavigationOwner, let nav,
                  nav.topViewController === page, nav.viewControllers.dropLast().last === owner,
                  !page.isMovingFromParent, !nav.isBeingDismissed else { return }
            nav.popViewController(animated: nav.viewIfLoaded?.window != nil)
        }
        nav.pushViewController(page, animated: nav.viewIfLoaded?.window != nil)
    }

    func numberOfSections(in tableView: UITableView) -> Int { rows.isEmpty ? 1 : 2 }

    private func accountSection(_ section: Int) -> Bool { !rows.isEmpty && section == 0 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        accountSection(section) ? rows.count : 1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if accountSection(indexPath.section) {
            let dequeued = tableView.dequeueReusableCell(withIdentifier: "account", for: indexPath)
            guard let cell = dequeued as? AccountSwitcherCell, rows.indices.contains(indexPath.row) else { return dequeued }
            cell.configure(rows[indexPath.row])
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "add", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = String(localized: "Add Account")
        content.image = UIImage(systemName: "plus.circle.fill")
        content.imageProperties.tintColor = .biliAccent
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard canInteract else { return }
        guard accountSection(indexPath.section) else {
            if indexPath == IndexPath(row: 0, section: rows.isEmpty ? 0 : 1) { addAccount() }
            return
        }
        guard rows.indices.contains(indexPath.row) else { return }
        let mid = rows[indexPath.row].mid
        guard mid != store.activeMid, store.accounts.contains(where: { $0.mid == mid }) else { return }
        store.switchTo(mid)
        onSwitch?()
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        accountSection(indexPath.section) && rows.indices.contains(indexPath.row)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard canInteract, accountSection(indexPath.section), rows.indices.contains(indexPath.row) else { return nil }
        let mid = rows[indexPath.row].mid
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
            done(self?.remove(mid) == true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    func remove(_ mid: String) -> Bool {
        guard canInteract, store.accounts.contains(where: { $0.mid == mid }) else { return false }
        store.remove(mid)
        return true
    }
}

private final class AccountSwitcherCell: UITableViewCell {
    private let avatar = PortraitAvatarImageView(frame: .zero)
    private let name = LoginForm.label(.body)
    private let detail = LoginForm.label(.caption1)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        avatar.tintColor = .tertiaryLabel
        avatar.backgroundColor = .secondarySystemFill
        let labels = UIStackView(arrangedSubviews: [name, detail])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [avatar, labels])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 40),
            avatar.heightAnchor.constraint(equalToConstant: 40),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.topAnchor.constraint(equalTo: margins.topAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ row: AccountSwitcherController.Row) {
        name.text = row.title
        detail.text = row.subtitle
        detail.isHidden = row.subtitle == nil
        detail.textColor = row.expired ? .systemOrange : .secondaryLabel
        avatar.configure(url: row.avatar ?? "", size: 40, scale: traitCollection.displayScale)
        accessoryView = row.active ? UIImageView(image: UIImage(systemName: "checkmark.circle.fill")) : nil
        accessibilityTraits = row.active ? [.button, .selected] : .button
        accessibilityLabel = [row.title, row.subtitle].compactMap { $0 }.joined(separator: ", ")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatar.cancel()
    }
}
