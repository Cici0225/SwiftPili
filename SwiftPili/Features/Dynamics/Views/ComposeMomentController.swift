import PhotosUI
import UIKit

@MainActor
final class ComposeMomentController: UIViewController, UITextViewDelegate {
    private let session: ComposeMomentSession
    var onPost: ComposeMomentSession.Post
    var onClose: () -> Void
    var accent: UIColor = .biliAccent {
        didSet {
            guard isViewLoaded, accent != oldValue else { return }
            view.tintColor = accent
            updatePhotoButton()
        }
    }

    let editor = UITextView()
    private let placeholder = UILabel()
    private let grid = UIStackView()
    private var displayedIDs: [UUID] = []
    private let statusLabel = UILabel()
    private let progress = UIActivityIndicatorView(style: .medium)
    private let progressRow = UIStackView()
    private let photoButton = UIButton(type: .system)
    private let loading = UIActivityIndicatorView(style: .medium)
    private let clearButton = UIButton(type: .system)
    private let counter = UILabel()
    private let posting = UIActivityIndicatorView(style: .medium)
    private lazy var postingItem = UIBarButtonItem(customView: posting)
    private lazy var postItem = UIBarButtonItem(
        title: String(localized: "Post"), style: .done, target: self, action: #selector(submit)
    )
    private var picker: CommentPhotoPickerSession?
    private var loadTask: Task<Void, Never>?
    private var postTask: Task<Void, Never>?

    init(session: ComposeMomentSession, onPost: @escaping ComposeMomentSession.Post, onClose: @escaping () -> Void) {
        self.session = session
        self.onPost = onPost
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = accent
        title = String(localized: "New Moment")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Cancel"), style: .plain, target: self, action: #selector(cancel)
        )
        let command = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(submit))
        command.discoverabilityTitle = postItem.title
        addKeyCommand(command)

        setupLayout()
        updateFonts()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (controller: ComposeMomentController, _: UITraitCollection) in controller.updateFonts()
        }
        // Restore only once. Representable updates must not reset selection, marked text or undo history.
        editor.text = session.text
        editor.delegate = self
        session.onChange = { [weak self] in self?.render() }
        render()
    }

    private func setupLayout() {
        editor.backgroundColor = .clear
        editor.textColor = .label
        editor.isScrollEnabled = false
        editor.accessibilityLabel = String(localized: "Share what's on your mind...")
        placeholder.text = editor.accessibilityLabel
        placeholder.textColor = .tertiaryLabel
        placeholder.numberOfLines = 0
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        editor.addSubview(placeholder)

        grid.axis = .vertical
        grid.spacing = 8
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        progressRow.spacing = 8
        progressRow.alignment = .center
        progressRow.addArrangedSubview(progress)
        progressRow.addArrangedSubview(statusLabel)
        let content = UIStackView(arrangedSubviews: [editor, grid, progressRow])
        content.axis = .vertical
        content.spacing = 14
        content.alignment = .center

        photoButton.addTarget(self, action: #selector(pickPhotos), for: .touchUpInside)
        clearButton.setTitle(String(localized: "Clear"), for: .normal)
        clearButton.tintColor = .secondaryLabel
        clearButton.addTarget(self, action: #selector(clear), for: .touchUpInside)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = UIStackView(arrangedSubviews: [photoButton, loading, spacer, clearButton, counter])
        bar.spacing = 14
        bar.alignment = .center
        let divider = UIView()
        divider.backgroundColor = .separator
        divider.alpha = 0.25
        let scroll = UIScrollView()
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        for item in [scroll, divider, bar] {
            view.addSubview(item)
            item.translatesAutoresizingMaskIntoConstraints = false
        }
        scroll.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            bar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
            divider.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -10),
            divider.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: divider.topAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            content.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            content.topAnchor.constraint(equalTo: guide.topAnchor, constant: 12),
            content.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16),
            editor.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24),
            editor.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            placeholder.topAnchor.constraint(equalTo: editor.topAnchor, constant: 8),
            placeholder.leadingAnchor.constraint(equalTo: editor.leadingAnchor, constant: 5),
            placeholder.widthAnchor.constraint(equalTo: editor.widthAnchor, constant: -10),
            grid.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -32),
            progressRow.widthAnchor.constraint(equalTo: grid.widthAnchor),
        ])
    }

    private func updateFonts() {
        editor.font = UIKitFeedFont.font(for: .messageBody, traitCollection: traitCollection)
        placeholder.font = editor.font
        statusLabel.font = .preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        clearButton.titleLabel?.font = statusLabel.font
        counter.font = UIKitFeedFont.font(for: .messageMeta, monospacedDigit: true, traitCollection: traitCollection)
        updatePhotoButton()
    }

    private func render() {
        placeholder.isHidden = !session.text.isEmpty
        counter.text = String(session.count)
        counter.textColor = session.count > 0 ? .secondaryLabel : .tertiaryLabel
        clearButton.isHidden = !session.hasContent
        clearButton.isEnabled = !session.isPosting
        navigationItem.leftBarButtonItem?.isEnabled = !session.isPosting
        postItem.isEnabled = session.canSubmit
        let right = session.isPosting ? postingItem : postItem
        if navigationItem.rightBarButtonItem !== right { navigationItem.rightBarButtonItem = right }
        session.isPosting ? posting.startAnimating() : posting.stopAnimating()
        session.isLoading ? loading.startAnimating() : loading.stopAnimating()
        progressRow.isHidden = !session.isPosting
        session.isPosting ? progress.startAnimating() : progress.stopAnimating()
        statusLabel.text = session.status
        updateGrid()
        photoButton.isEnabled = session.remaining > 0 && !session.isPosting && !session.isLoading
    }

    private func updatePhotoButton() {
        let full = session.remaining == 0
        let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        var config = UIButton.Configuration.plain()
        config.title = "\(session.photos.count)/\(ComposeMomentSession.maxImages)"
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
            return outgoing
        }
        config.image = UIImage(systemName: full ? "photo.fill" : "photo.on.rectangle.angled")
        config.preferredSymbolConfigurationForImage = .init(textStyle: full ? .caption1 : .body)
        config.imagePadding = 5
        config.cornerStyle = .capsule
        config.contentInsets = full ? .zero : .init(top: 6, leading: 10, bottom: 6, trailing: 10)
        config.baseForegroundColor = full ? .secondaryLabel : accent
        config.background.backgroundColor = full ? .clear : accent.withAlphaComponent(0.12)
        photoButton.configuration = config
    }

    private func updateGrid() {
        let ids = session.photos.map(\.id)
        grid.isHidden = ids.isEmpty
        grid.isUserInteractionEnabled = !session.isPosting
        guard displayedIDs != ids else { return }
        displayedIDs = ids
        updatePhotoButton()
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: ids.count, by: 3) {
            let row = UIStackView()
            row.spacing = 8
            row.distribution = .fillEqually
            for index in start..<(start + 3) {
                row.addArrangedSubview(index < ids.count ? tile(session.photos[index]) : UIView())
            }
            grid.addArrangedSubview(row)
        }
    }

    private func tile(_ photo: ComposeMomentPhoto) -> UIView {
        let image = UIImageView(image: photo.image)
        image.isUserInteractionEnabled = true
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.layer.cornerRadius = 10
        image.layer.cornerCurve = .continuous
        image.heightAnchor.constraint(equalTo: image.widthAnchor).isActive = true
        let button = UIButton(primaryAction: UIAction { [weak self, id = photo.id] _ in
            guard let self else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) {
                self.session.remove(id)
                self.view.layoutIfNeeded()
            }
        })
        let palette = UIImage.SymbolConfiguration(paletteColors: [.white, .black.withAlphaComponent(0.65)])
        let symbol = UIImage(systemName: "xmark.circle.fill", withConfiguration: palette)
        button.setImage(symbol, for: .normal)
        button.setPreferredSymbolConfiguration(.init(textStyle: .title3), forImageIn: .normal)
        button.accessibilityLabel = String(localized: "Remove Photo")
        button.translatesAutoresizingMaskIntoConstraints = false
        image.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: image.topAnchor),
            button.trailingAnchor.constraint(equalTo: image.trailingAnchor),
            button.widthAnchor.constraint(equalToConstant: 36),
            button.heightAnchor.constraint(equalTo: button.widthAnchor),
        ])
        return image
    }

    func textViewDidChange(_ textView: UITextView) {
        session.edit(textView.text)
    }

    @objc private func pickPhotos() {
        guard photoButton.isEnabled, picker == nil, presentedViewController == nil else { return }
        let restoreFocus = editor.isFirstResponder
        editor.resignFirstResponder()
        let selection = editor.selectedRange
        let picker = CommentPhotoPickerSession(selectionLimit: session.remaining)
        self.picker = picker
        picker.present(from: self) { [weak self, weak picker] results in
            guard let self, let picker, self.picker === picker else { return }
            self.picker = nil
            if restoreFocus {
                self.editor.becomeFirstResponder()
                self.editor.selectedRange = selection
            }
            guard !results.isEmpty else { return }
            let providers = results.map { CommentUploadImage.SendableProvider($0.itemProvider) }
            self.loadTask = Task { [session = self.session] in
                await session.loadPhotos(count: providers.count) { index in
                    try? await CommentUploadImage.read(providers[index])
                }
            }
        }
    }

    @objc private func clear() {
        guard !session.isPosting else { return }
        loadTask?.cancel()
        editor.text = ""
        session.clear()
    }

    @objc func submit() {
        guard postTask == nil, picker == nil, presentedViewController == nil, session.canSubmit else { return }
        editor.unmarkText()
        postTask = Task { [weak self, session, onPost] in
            let outcome = await session.submit(onPost)
            guard let self, !Task.isCancelled else { return }
            self.postTask = nil
            switch outcome {
            case .posted:
                self.onClose()
            case .failed(let message):
                let alert = UIAlertController(title: String(localized: "Operation Failed"), message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                self.present(alert, animated: true)
            case .cancelled:
                break
            }
        }
    }

    @objc func cancel() {
        guard !session.isPosting else { return }
        stop()
        onClose()
    }

    func stop() {
        session.onChange = nil
        picker?.cancel()
        picker = nil
        loadTask?.cancel()
        postTask?.cancel()
    }
}
