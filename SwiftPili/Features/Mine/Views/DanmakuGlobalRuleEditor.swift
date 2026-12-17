import UIKit

@MainActor
final class DanmakuGlobalRuleEditor: UITableViewController, UITextFieldDelegate {
    let account: DanmakuGlobalCloud.Source
    private let cloud: DanmakuGlobalCloud
    private let close: () -> Void
    let kindControl = UISegmentedControl(items: [String(localized: "Keyword"), String(localized: "Regex")])
    let field = UITextField()
    private let feedback = DanmakuGlobalCell.label(nil, .footnote, color: .systemRed)
    private lazy var addButton = UIBarButtonItem(title: String(localized: "Add"), style: .done,
                                                target: self, action: #selector(submit))
    private var failure: String?
    private var retired = false
    private(set) var task: Task<Void, Never>?

    init(cloud: DanmakuGlobalCloud, account: DanmakuGlobalCloud.Source, close: @escaping () -> Void) {
        self.cloud = cloud
        self.account = account
        self.close = close
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Add Cloud Filter Rule")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            guard let self, !retired, task == nil else { return }
            close()
        })
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionFooterHeight = 24
        kindControl.selectedSegmentIndex = 0
        kindControl.addTarget(self, action: #selector(edited), for: .valueChanged)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .done
        field.adjustsFontForContentSizeCategory = true
        field.delegate = self
        field.addTarget(self, action: #selector(edited), for: .editingChanged)
        refresh()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? String(localized: "Rule Type") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        DanmakuGlobalCell(path.section == 0 ? kindControl : field)
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 1 else { return nil }
        let footer = DanmakuGlobalCell.stack([feedback], vertical: true)
        footer.isLayoutMarginsRelativeArrangement = true
        footer.directionalLayoutMargins = .init(top: 6, leading: 16, bottom: 4, trailing: 16)
        return footer
    }

    private var kind: CloudDanmakuFilterRule.RuleKind { kindControl.selectedSegmentIndex == 1 ? .regex : .keyword }

    private var validation: Result<String, CloudDanmakuFilterValidationError> {
        CloudDanmakuFilterValidation.validate(pattern: field.text ?? "", kind: kind, existingRules: cloud.rules)
    }

    @objc private func edited() {
        failure = nil
        refresh()
    }

    func refresh() {
        guard isViewLoaded, !retired else { return }
        let busy = task != nil
        navigationController?.isModalInPresentation = busy
        navigationItem.leftBarButtonItem?.isEnabled = !busy
        kindControl.isEnabled = !busy
        field.isEnabled = !busy
        field.placeholder = kind == .regex ? String(localized: "Regular expression pattern") : String(localized: "Keyword to block")
        field.font = kind == .regex
            ? UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
            : .preferredFont(forTextStyle: .body)
        if busy {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            navigationItem.rightBarButtonItem = addButton
        }
        var message = failure
        addButton.isEnabled = false
        switch validation {
        case .success: addButton.isEnabled = !busy && field.markedTextRange == nil && cloud.admits(account)
        case .failure(.empty): break
        case .failure(.duplicate): message = String(localized: "This cloud filter rule already exists.")
        case .failure(.invalidRegex(let reason)):
            message = String(format: String(localized: "Invalid regular expression: %@"), reason)
        }
        if feedback.text != message {
            feedback.text = message
            UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return false
    }

    @objc func submit() {
        guard !retired, task == nil, cloud.admits(account), field.markedTextRange == nil,
              case .success(let pattern) = validation else { return }
        failure = nil
        task = Task { [weak self, cloud, account, kind] in
            do {
                try await cloud.add(kind, pattern: pattern, for: account)
                guard let self, !retired, cloud.admits(account) else { return }
                task = nil
                close()
            } catch {
                guard let self, !retired, cloud.admits(account) else { return }
                task = nil
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    failure = error.localizedDescription
                    PlayerLog.log("[DanmakuSettings] add cloud filter failed: \(error)")
                }
                refresh()
            }
        }
        refresh()
    }

    func tearDown() {
        retired = true
        task?.cancel()
        task = nil
    }
}
