import Observation
import UIKit

extension CommentCheckPageController {
    convenience init(access: ExperimentalAccessReceipt) {
        self.init(check: CommentCheckOperation(access: access)) {
            let experiments = ExperimentalSettingsStore.shared
            return .init(account: AccountManager.shared.activeMid, loggedIn: AuthManager.shared.isLoggedIn,
                         current: experiments.isCurrentAccess(access), storageError: experiments.storageError)
        }
    }
}

@MainActor
protocol CommentCheckRunning: AnyObject {
    var input: CommentCheckOperation.Input? { get }
    var phase: CommentCheckOperation.Phase? { get }
    var result: CommentCheckOperation.Result? { get }
    var canRetryVerification: Bool { get }
    func canPost(oid: String, message: String) -> Bool
    func post(oid: String, message: String)
    func retryVerification()
    func retire()
}

extension CommentCheckOperation: CommentCheckRunning {}

@MainActor
final class CommentCheckPageController: UITableViewController, UITextViewDelegate {
    struct Session: Equatable {
        let account: String?
        let loggedIn: Bool
        let current: Bool
        let storageError: String?

        var available: Bool { loggedIn && current && storageError == nil }
    }

    private struct Section {
        var header: String? = nil
        var footer: String? = nil
        var cells: [UITableViewCell]
    }

    private let check: any CommentCheckRunning
    private let session: () -> Session
    private var displayedSession: Session?
    private var sections: [Section] = []
    private enum Lifecycle { case active, disappearing, suspended, retired }
    private var lifecycle: Lifecycle = .active
    private var observing = false
    private let aid = UITextField()
    private let message = UITextView()
    private let placeholder = UILabel()
    private let post = UIButton(type: .system)
    private let validation = UILabel()
    private lazy var validationCell = cell(validation)

    init(check: any CommentCheckRunning, session: @escaping () -> Session) {
        self.check = check
        self.session = session
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = .clear
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = false
        aid.placeholder = String(localized: "Video AID")
        aid.keyboardType = .numberPad
        aid.font = .preferredFont(forTextStyle: .body)
        aid.adjustsFontForContentSizeCategory = true
        aid.addAction(UIAction { [weak self] _ in self?.draftChanged() }, for: .editingChanged)
        message.delegate = self
        message.font = aid.font
        message.adjustsFontForContentSizeCategory = true
        message.backgroundColor = .clear
        message.isScrollEnabled = false
        message.textContainerInset = .zero
        message.textContainer.lineFragmentPadding = 0
        placeholder.text = String(localized: "Comment text to post")
        placeholder.font = message.font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        message.accessibilityLabel = placeholder.text
        message.addSubview(placeholder)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: message.frameLayoutGuide.topAnchor),
            placeholder.leadingAnchor.constraint(equalTo: message.frameLayoutGuide.leadingAnchor),
            placeholder.trailingAnchor.constraint(equalTo: message.frameLayoutGuide.trailingAnchor),
        ])
        validation.font = .preferredFont(forTextStyle: .footnote)
        validation.adjustsFontForContentSizeCategory = true
        validation.numberOfLines = 0
        validation.textColor = .secondaryLabel
        configure(post, title: String(localized: "Post & Check")) { controller in
            guard controller.canSubmit else { return }
            controller.check.post(oid: controller.aid.text ?? "", message: controller.message.text)
        }
        sections = [Section(footer: String(localized: "Checks anonymous public visibility after posting."),
                            cells: [cell(aid), cell(message)]), Section(cells: [cell(post)])]
        refresh(initial: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard lifecycle == .suspended || lifecycle == .disappearing else { return }
        lifecycle = .active
        refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Block taps immediately, but keep the check alive if an interactive pop is cancelled.
        guard lifecycle == .active else { return }
        lifecycle = .disappearing
        post.isEnabled = false
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard lifecycle == .active || lifecycle == .disappearing else { return }
        lifecycle = .suspended
        post.isEnabled = false
        check.retire()
    }

    func tearDown() {
        guard lifecycle != .retired else { return }
        let alreadyRetired = lifecycle == .suspended
        lifecycle = .retired
        if !alreadyRetired { check.retire() }
        message.delegate = nil
        post.isEnabled = false
    }

    private var canSubmit: Bool {
        let current = session()
        return lifecycle == .active && current == displayedSession && current.available && check.phase == nil
            && check.canPost(oid: aid.text ?? "", message: message.text)
    }

    private func refresh(initial: Bool = false) {
        guard lifecycle == .active else { return }
        let current = session()
        if let prior = displayedSession, prior != current,
           !current.available || prior.account != current.account || prior.loggedIn != current.loggedIn {
            check.retire()
        }
        displayedSession = current
        if !observing {
            observing = true
            withObservationTracking {
                _ = session()
                _ = check.input
                _ = check.phase
                _ = check.result
                _ = check.canRetryVerification
                tableView.tintColor = .biliAccent
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.observing = false
                    self?.refresh()
                }
            }
        }

        if initial {
            updateRows(initial: true)
            tableView.reloadData()
        } else {
            // Keep both editors in place, including the keyboard's marked text and selection.
            UIView.performWithoutAnimation {
                tableView.performBatchUpdates { self.updateRows(initial: false) }
            }
        }
    }

    private func updateRows(initial: Bool) {
        guard let current = displayedSession else { return }
        let oldCount = sections.count
        let hadCancel = sections[1].cells.count > 1
        let checking = check.phase != nil
        if checking && !hadCancel {
            let cancel = UIButton(type: .system)
            configure(cancel, title: String(localized: "Cancel")) { $0.check.retire() }
            sections[1].cells.append(cell(cancel))
        } else if !checking && hadCancel {
            sections[1].cells.removeLast()
        }
        sections.removeSubrange(2...)
        appendStatus(current)
        updateDraft(initial: initial)
        guard !initial else { return }
        let cancelPath = IndexPath(row: 1, section: 1)
        if checking && !hadCancel { tableView.insertRows(at: [cancelPath], with: .none) }
        if !checking && hadCancel { tableView.deleteRows(at: [cancelPath], with: .none) }
        tableView.deleteSections(IndexSet(integersIn: 2..<oldCount), with: .none)
        tableView.insertSections(IndexSet(integersIn: 2..<sections.count), with: .none)
    }

    func textViewDidChange(_ textView: UITextView) { draftChanged() }

    private func draftChanged() {
        guard lifecycle == .active else { return }
        UIView.performWithoutAnimation {
            tableView.performBatchUpdates { self.updateDraft() }
        }
    }

    private func updateDraft(initial: Bool = false) {
        placeholder.isHidden = !message.text.isEmpty
        post.isEnabled = canSubmit
        let hint = check.phase == nil ? Self.validationMessage(oid: aid.text ?? "", message: message.text) : nil
        validation.text = hint
        let path = IndexPath(row: 2, section: 0)
        if hint != nil, sections[0].cells.count == 2 {
            sections[0].cells.append(validationCell)
            if !initial { tableView.insertRows(at: [path], with: .none) }
        } else if hint == nil, sections[0].cells.count == 3 {
            sections[0].cells.removeLast()
            if !initial { tableView.deleteRows(at: [path], with: .none) }
        }
    }

    static func validationMessage(oid: String, message: String) -> String? {
        let valid = Int(oid.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 > 0 } ?? false
        let hasText = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch (valid, hasText) {
        case (false, false): return String(localized: "Please enter a positive video AID and comment before posting.")
        case (false, true): return String(localized: "Please enter a positive video AID before posting.")
        case (true, false): return String(localized: "Please enter comment text before posting.")
        case (true, true): return nil
        }
    }

    private func appendStatus(_ current: Session) {
        if let input = check.input {
            let video = UITableViewCell()
            var content = UIListContentConfiguration.valueCell()
            content.text = String(localized: "Video AID")
            content.secondaryText = String(input.oid)
            video.contentConfiguration = content
            let text = UITextView()
            text.isEditable = false
            text.isSelectable = true
            text.isScrollEnabled = false
            text.backgroundColor = .clear
            text.textContainerInset = .zero
            text.textContainer.lineFragmentPadding = 0
            text.font = .preferredFont(forTextStyle: .body)
            text.adjustsFontForContentSizeCategory = true
            text.text = input.message
            sections.append(Section(header: String(localized: "Comment being checked"), cells: [video, cell(text)]))
        }
        if let phase = check.phase {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            let title = phase == .posting ? String(localized: "Posting comment…")
                                         : String(localized: "Comment posted — verifying visibility…")
            let line = UIStackView(arrangedSubviews: [spinner, label(title, color: .label)])
            line.spacing = 8
            line.alignment = .center
            line.isAccessibilityElement = true
            line.accessibilityLabel = title
            sections.append(Section(footer: String(localized: "Stopping this check does not delete a posted comment."),
                                    cells: [cell(line)]))
        }
        if let result = check.result {
            var rows = [resultCell(result)]
            if check.canRetryVerification {
                let retry = UIButton(type: .system)
                configure(retry, title: String(localized: "Retry visibility check")) { controller in
                    guard controller.session() == controller.displayedSession, controller.check.canRetryVerification,
                          controller.check.result?.replyID == result.replyID else { return }
                    controller.check.retryVerification()
                }
                rows.append(cell(retry))
                rows.append(cell(label(String(localized: "Checks the same posted reply without sending another comment."),
                                       style: .footnote)))
            }
            sections.append(Section(header: String(localized: "Result"), cells: rows))
        }
        if let error = current.storageError {
            sections.append(Section(cells: [cell(label(error))]))
        } else if !current.current {
            let unavailable = String(localized: "Comment tools are unavailable for this session. Reopen this page after enabling them in settings.")
            sections.append(Section(cells: [cell(label(unavailable))]))
        }
        if !current.loggedIn {
            sections.append(Section(cells: [cell(label(String(localized: "Login required to post comments")))]))
        }
    }

    private func resultCell(_ result: CommentCheckOperation.Result) -> UITableViewCell {
        let title: String
        let detail: String
        switch result.outcome {
        case .visible:
            title = String(localized: "Comment is publicly visible")
            detail = String(localized: "The posted reply was found in an anonymous public query.")
        case .notFound:
            title = String(localized: "Not found in this check")
            detail = String(localized: "Completed public queries did not find this reply. Delays or limited query results may explain this; it is not a moderation verdict.")
        case .indeterminate:
            title = String(localized: "Unable to determine visibility")
            detail = result.replyID == nil
                ? String(localized: "Submission was accepted without a usable reply ID, so visibility cannot be checked. Do not resend just to retry verification.")
                : String(localized: "A public query could not be completed. Visibility is unknown.")
        case .submissionFailed:
            title = String(localized: "Comment submission failed")
            detail = String(localized: "The request failed. The server may still have received the comment; check before posting again.")
        }
        let icon = UIImageView(image: UIImage(systemName: result.outcome.symbol))
        icon.isAccessibilityElement = false
        icon.tintColor = result.outcome == .visible ? .systemGreen : .secondaryLabel
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let heading = label(title, style: .subheadline, color: .label)
        heading.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        let copy = UIStackView(arrangedSubviews: [heading, label(detail, style: .footnote)])
        copy.axis = .vertical
        copy.spacing = 6
        if result.outcome == .submissionFailed, let error = result.errorMessage {
            copy.addArrangedSubview(label(error, style: .footnote))
        }
        if let id = result.replyID { copy.addArrangedSubview(label("rpid: \(id)", style: .caption1)) }
        let row = UIStackView(arrangedSubviews: [icon, copy])
        row.spacing = 8
        row.alignment = .top
        return cell(row)
    }

    private func label(_ text: String, style: UIFont.TextStyle = .body, color: UIColor = .secondaryLabel) -> UILabel {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        return label
    }

    private func configure(_ button: UIButton, title: String, action: @escaping (CommentCheckPageController) -> Void) {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 0
        button.contentHorizontalAlignment = .leading
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, self.lifecycle == .active, let button, button.isEnabled,
                  self.sections.contains(where: { section in
                      section.cells.contains { button.isDescendant(of: $0) }
                  }) else { return }
            action(self)
            self.refresh()
        }, for: .primaryActionTriggered)
    }

    private func cell(_ content: UIView) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.contentView.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let margins = cell.contentView.layoutMarginsGuide
        let inset: CGFloat = content is UIButton ? 0 : 11
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            content.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: inset),
            content.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -inset),
            cell.contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        return cell
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].cells.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].header }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].footer }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        sections[path.section].cells[path.row]
    }
}
