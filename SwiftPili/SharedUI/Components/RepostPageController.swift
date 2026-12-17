import UIKit

struct RepostPageQuote {
    let id: String
    let author: String
    let summary: String

    init(_ item: DynamicFeedResult.DynamicItem) {
        id = item.id
        author = "@\(item.modules?.moduleAuthor?.name ?? "")"
        let dynamic = item.modules?.moduleDynamic
        if let text = dynamic?.desc?.text, !text.isEmpty {
            summary = text
            return
        }
        let major = dynamic?.major
        summary = major?.archive?.title
            ?? major?.opus?.title
            ?? major?.opus?.summary?.text
            ?? major?.article?.title
            ?? major?.pgc?.title
            ?? major?.common?.title
            ?? "动态"
    }
}

@MainActor
final class RepostPageController: UIViewController, UITextViewDelegate {
    typealias Post = @MainActor (String) async -> Bool

    let editor = UITextView()
    private let placeholder = UILabel()
    private let author = UILabel()
    private let summary = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var postItem = UIBarButtonItem(
        title: String(localized: "Repost"), style: .done, target: self, action: #selector(submit)
    )
    private var onRepost: Post?
    private var onClose: (() -> Void)?
    private var canPost: () -> Bool = { false }
    private var quoteID: String?
    private var account = AuthManager.shared.sessionGeneration
    private var stopped = false
    private(set) var postTask: Task<Void, Never>?

    func update(quote: RepostPageQuote, canPost: @escaping () -> Bool,
                onRepost: @escaping Post, onClose: @escaping () -> Void) {
        guard !stopped else { return }
        let session = AuthManager.shared.sessionGeneration
        if let quoteID, quoteID != quote.id || account != session {
            postTask?.cancel()
            finishPosting()
            editor.unmarkText()
            editor.text = ""
            editor.undoManager?.removeAllActions()
            placeholder.isHidden = false
            failureAlert?.dismiss(animated: false)
        }
        quoteID = quote.id
        account = session
        // The text view owns its draft, marked text and undo stack across sheet updates.
        self.canPost = canPost
        self.onRepost = onRepost
        self.onClose = onClose
        author.text = quote.author
        author.textColor = .biliAccent
        summary.text = quote.summary
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        title = postItem.title
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Cancel"), style: .plain, target: self, action: #selector(cancel)
        )
        navigationItem.rightBarButtonItem = postItem
        let command = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(submit))
        command.discoverabilityTitle = postItem.title
        addKeyCommand(command)

        editor.delegate = self
        editor.backgroundColor = .clear
        editor.font = .preferredFont(forTextStyle: .body)
        editor.adjustsFontForContentSizeCategory = true
        editor.keyboardDismissMode = .interactive
        editor.accessibilityLabel = String(localized: "Say something... (optional)")
        placeholder.text = editor.accessibilityLabel
        placeholder.font = editor.font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.numberOfLines = 0
        placeholder.textColor = .tertiaryLabel
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        editor.addSubview(placeholder)

        author.font = UIKitFeedFont.systemFont(textStyle: .subheadline, weight: .semibold, traitCollection: traitCollection)
        author.adjustsFontForContentSizeCategory = true
        author.numberOfLines = 0
        summary.font = .preferredFont(forTextStyle: .footnote)
        summary.adjustsFontForContentSizeCategory = true
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 3
        let quote = UIStackView(arrangedSubviews: [author, summary])
        quote.axis = .vertical
        quote.spacing = 4
        quote.isLayoutMarginsRelativeArrangement = true
        quote.directionalLayoutMargins = .init(top: 12, leading: 12, bottom: 12, trailing: 12)
        quote.backgroundColor = .secondarySystemBackground
        quote.layer.cornerRadius = AppRadius.control
        quote.layer.cornerCurve = .continuous

        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let content = UIStackView(arrangedSubviews: [editor, quote])
        content.axis = .vertical
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        let frame = scroll.frameLayoutGuide
        let bounds = scroll.contentLayoutGuide
        let fit = content.heightAnchor.constraint(lessThanOrEqualTo: frame.heightAnchor, constant: -32)
        fit.priority = .init(749)
        let preferred = editor.heightAnchor.constraint(equalToConstant: 140)
        preferred.priority = .defaultLow
        let padding = editor.textContainer.lineFragmentPadding
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            content.topAnchor.constraint(equalTo: bounds.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: bounds.bottomAnchor, constant: -16),
            content.leadingAnchor.constraint(equalTo: bounds.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: bounds.trailingAnchor, constant: -16),
            content.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -32),
            editor.heightAnchor.constraint(greaterThanOrEqualToConstant: 80), preferred, fit,
            placeholder.topAnchor.constraint(equalTo: editor.frameLayoutGuide.topAnchor, constant: editor.textContainerInset.top),
            placeholder.leadingAnchor.constraint(equalTo: editor.frameLayoutGuide.leadingAnchor, constant: padding),
            placeholder.trailingAnchor.constraint(equalTo: editor.frameLayoutGuide.trailingAnchor, constant: -padding),
        ])
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = textView.hasText
    }

    private var submissionAllowed: Bool {
        !stopped && account == AuthManager.shared.sessionGeneration && canPost()
    }

    @objc func submit() {
        guard postTask == nil, presentedViewController == nil, onRepost != nil else { return }
        editor.unmarkText()
        let message = editor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard submissionAllowed else { showFailure(); return }
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        postTask = Task { [weak self] in
            guard !Task.isCancelled, let onRepost = self?.onRepost else { return }
            guard self?.submissionAllowed == true else { self?.finishPosting(); return }
            let success = await onRepost(message)
            guard let self, !Task.isCancelled else { return }
            self.finishPosting()
            guard self.submissionAllowed else { return }
            if success { self.close() } else { self.showFailure() }
        }
    }

    private func finishPosting() {
        postTask = nil
        spinner.stopAnimating()
        navigationItem.rightBarButtonItem = postItem
    }

    private weak var failureAlert: UIAlertController?

    private func showFailure() {
        guard viewIfLoaded?.window != nil else { return }
        let alert = UIAlertController(title: String(localized: "Operation Failed"),
                                      message: String(localized: "Repost failed — try again"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        failureAlert = alert
        present(alert, animated: true)
    }

    @objc func cancel() { close() }

    private func close() {
        let close = onClose
        stop()
        close?()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        postTask?.cancel()
        postTask = nil
        onRepost = nil
        onClose = nil
        canPost = { false }
        editor.resignFirstResponder()
    }
}
