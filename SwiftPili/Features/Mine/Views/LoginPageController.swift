import UIKit

enum LoginMethod: Int, CaseIterable {
    case qr, sms, password

    var title: String {
        switch self {
        case .qr: String(localized: "QR Code")
        case .sms: String(localized: "SMS")
        case .password: String(localized: "Password")
        }
    }
}

final class LoginPageController: UIViewController {
    let methods = UISegmentedControl(items: LoginMethod.allCases.map(\.title))
    private let pushed: Bool
    private let makePanel: (LoginMethod) -> LoginPanelController
    private(set) var panel: LoginPanelController?
    private lazy var column: UILayoutGuide = {
        let guide = UILayoutGuide()
        view.addLayoutGuide(guide)
        return guide
    }()
    private var columnWidth: NSLayoutConstraint!
    private var columnCenter: NSLayoutConstraint!
    private let companionView = UIView()
    private let companionTitle = LoginForm.label(.title2)
    private let companionBody = LoginForm.label(.subheadline, color: .secondaryLabel)
    private let companionIcon = UIImageView()
    private var companionLeading: NSLayoutConstraint!
    private var companionWidth: NSLayoutConstraint!
    private var visible = false
    private(set) var leaving = false
    private var pendingLogin = false
    private var finished = false
    var onLogin: (() -> Void)?

    init(pushed: Bool = false, makePanel: @escaping (LoginMethod) -> LoginPanelController = { method in
        switch method {
        case .qr: QRLoginController()
        case .sms: SMSLoginView()
        case .password: PasswordLoginView()
        }
    }) {
        self.pushed = pushed
        self.makePanel = makePanel
        super.init(nibName: nil, bundle: nil)
        if pushed {
            title = String(localized: "Login")
            navigationItem.largeTitleDisplayMode = .never
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.trackDivisionLayout()
        view.backgroundColor = pushed ? .systemGroupedBackground : .clear
        if pushed {
            additionalSafeAreaInsets.bottom = SettingsScaffoldingMetrics.bottomClearance(for: traitCollection)
        }
        let safe = view.safeAreaLayoutGuide
        let fill = column.widthAnchor.constraint(equalTo: safe.widthAnchor)
        fill.priority = .init(999)
        columnWidth = column.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.form)
        columnCenter = column.centerXAnchor.constraint(equalTo: safe.centerXAnchor)
        NSLayoutConstraint.activate([
            fill, columnWidth,
            column.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            columnCenter,
            column.topAnchor.constraint(equalTo: view.topAnchor),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        setupCompanionPane(in: safe)

        methods.selectedSegmentIndex = LoginMethod.qr.rawValue
        methods.addTarget(self, action: #selector(selectMethod), for: .valueChanged)
        methods.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(methods)
        NSLayoutConstraint.activate([
            methods.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            methods.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 16),
            methods.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -16),
        ])
        selectMethod()
    }

    private func setupCompanionPane(in safe: UILayoutGuide) {
        companionView.translatesAutoresizingMaskIntoConstraints = false
        companionView.isHidden = true
        view.addSubview(companionView)

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = AppRadius.panel
        card.layer.cornerCurve = .continuous
        companionView.addSubview(card)

        companionIcon.image = UIImage(systemName: "person.crop.circle.badge.checkmark")
        companionIcon.preferredSymbolConfiguration = .init(pointSize: 44, weight: .regular)
        companionIcon.tintColor = .biliAccent
        companionIcon.contentMode = .scaleAspectFit

        companionTitle.font = .preferredFont(forTextStyle: .title2)
        companionTitle.textAlignment = .center
        companionTitle.text = String(localized: "Login")

        companionBody.textAlignment = .center
        companionBody.text = String(localized: "Scan the QR code with the Bilibili app, or sign in with SMS or password.")

        let stack = UIStackView(arrangedSubviews: [companionIcon, companionTitle, companionBody])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        companionLeading = companionView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        companionWidth = companionView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            companionLeading,
            companionWidth,
            companionView.topAnchor.constraint(equalTo: safe.topAnchor),
            companionView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            card.centerYAnchor.constraint(equalTo: companionView.centerYAnchor),
            card.leadingAnchor.constraint(equalTo: companionView.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: companionView.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
        ])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if pushed {
            let next = SettingsScaffoldingMetrics.bottomClearance(for: traitCollection)
            if additionalSafeAreaInsets.bottom != next {
                additionalSafeAreaInsets.bottom = next
            }
        }
        let safe = view.safeAreaLayoutGuide.layoutFrame
        guard safe.width > 0 else { return }
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        if let panes = DetailSplitPolicy.panes(in: safe, division: view.activeVerticalDivision, rtl: rtl) {
            companionView.isHidden = false
            companionLeading.constant = panes.primary.minX
            companionWidth.constant = panes.primary.width
            columnWidth.constant = min(ReadableWidth.form, panes.companion.width)
            columnCenter.constant = panes.companion.midX - safe.midX
        } else {
            companionView.isHidden = true
            columnWidth.constant = ReadableWidth.form
            columnCenter.constant = 0
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installTitle()
    }

    private func installTitle() {
        guard pushed, !finished, let owner = libraryNavigationOwner,
              owner.navigationController?.topViewController === owner else { return }
        owner.navigationItem.title = title
        owner.navigationItem.largeTitleDisplayMode = .never
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !finished else { return }
        installTitle()
        leaving = false
        visible = true
        if pendingLogin {
            completeLogin()
        } else if panel?.active == true {
            // A captcha request may have finished while the swipe was in progress.
            panel?.handleState()
        } else {
            panel?.activate()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if panel?.sheet == nil { leaving = true }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // A sheet may adapt to full screen in compact height.
        guard panel?.sheet == nil else { return }
        visible = false
        pendingLogin = false
        panel?.deactivate()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil { tearDown() }
    }

    private func completeLogin() {
        guard visible, !finished else { return }
        // A swipe back or a sheet dismissal can still be cancelled.
        if leaving { pendingLogin = true; return }
        if let owner = libraryNavigationOwner {
            guard let nav = owner.navigationController, nav.topViewController === owner,
                  !owner.isMovingFromParent, !nav.isBeingDismissed else { return }
        }
        pendingLogin = false
        finished = true
        methods.isEnabled = false
        onLogin?()
    }

    @objc private func selectMethod() {
        guard !finished, !leaving, panel?.sheet == nil,
              let method = LoginMethod(rawValue: methods.selectedSegmentIndex) else { return }
        view.endEditing(true)
        removePanel()
        let next = makePanel(method)
        panel = next
        view.backgroundColor = pushed || method != .qr ? .systemGroupedBackground : .clear
        next.onLogin = { [weak self, weak next] in
            guard let self, let next, self.panel === next else { return }
            self.completeLogin()
        }
        addChild(next)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(next.view)
        NSLayoutConstraint.activate([
            next.view.topAnchor.constraint(equalTo: methods.bottomAnchor, constant: 8),
            next.view.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            next.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        next.didMove(toParent: self)
        if visible { next.activate() }
    }

    private func removePanel() {
        guard let panel else { return }
        panel.tearDown()
        panel.willMove(toParent: nil)
        panel.view.removeFromSuperview()
        panel.removeFromParent()
        self.panel = nil
    }

    func tearDown() {
        finished = true
        visible = false
        pendingLogin = false
        methods.isEnabled = false
        onLogin = nil
        removePanel()
    }
}
