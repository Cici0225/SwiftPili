import ImageIO
import UIKit

struct ChatPhoto: Sendable {
    let id = UUID()
    let preview: UIImage
    let jpegData: Data
    let width: Int
    let height: Int

    nonisolated static func prepare(_ data: Data) throws -> Self {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                throw CommentUploadImage.PreparationError.unreadable
            }
            func thumbnail(_ limit: Int) throws -> CGImage {
                try Task.checkCancellation()
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw CommentUploadImage.PreparationError.unreadable
                }
                return image
            }
            let image = try thumbnail(1600)
            guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else {
                throw CommentUploadImage.PreparationError.unreadable
            }
            return Self(preview: UIImage(cgImage: try thumbnail(136)), jpegData: jpeg,
                        width: image.width, height: image.height)
        }
    }
}

@MainActor
final class ChatComposerView: UIView, UITextViewDelegate {
    var sendMessage: (@MainActor (String) async throws -> Void)?
    var sendImage: (@MainActor (Data, Int, Int) async throws -> Void)?
    var onPick: ((Int) -> Void)?
    var onFailure: ((String) -> Void)?
    var isAuthenticated = false {
        didSet { if oldValue != isAuthenticated { refresh() } }
    }

    let editor = UITextView()
    private let placeholder = UILabel()
    private let barContainer = UIView()
    private let surface = GlassBackdropSurface()
    private let addButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private let strip = UIScrollView()
    private let thumbnails = UIStackView()
    private lazy var barHeight = barContainer.heightAnchor.constraint(equalToConstant: UnifiedComposerMetrics.barMinHeight)
    private var lastWidth: CGFloat = 0
    private var reducedTransparency: Bool?
    private var submission = CommentComposerSubmission()
    private var sending: Task<Void, Never>?
    private var preparing: Task<Void, Never>?
    private(set) var photos: [ChatPhoto] = []

    struct Draft {
        let text: String
        let selection: NSRange
        let photos: [ChatPhoto]
    }

    var draft: Draft? {
        guard isAuthenticated, !submission.isSending, !editor.text.isEmpty || !photos.isEmpty else { return nil }
        return Draft(text: editor.text, selection: editor.selectedRange, photos: photos)
    }

    func restore(_ draft: Draft) {
        guard isAuthenticated, editor.text.isEmpty, photos.isEmpty, preparing == nil, !submission.isSending else { return }
        editor.text = draft.text
        editor.selectedRange = draft.selection
        for photo in draft.photos { append(photo) }
        textViewDidChange(editor)
    }

    var slots: Int { max(0, 9 - photos.count) }
    private var text: String { editor.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSend: Bool {
        isAuthenticated && !submission.isSending && preparing == nil && (!text.isEmpty || !photos.isEmpty)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView(arrangedSubviews: [strip, barContainer])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        strip.isHidden = true
        strip.showsHorizontalScrollIndicator = false
        thumbnails.spacing = 10
        thumbnails.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(thumbnails)
        let stripHeight = strip.heightAnchor.constraint(equalToConstant: 72)
        stripHeight.priority = UILayoutPriority(999)

        editor.delegate = self
        editor.backgroundColor = .clear
        editor.isScrollEnabled = false
        editor.contentInsetAdjustmentBehavior = .never
        editor.textContainerInset = .zero
        editor.textContainer.lineFragmentPadding = 0
        editor.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        editor.accessibilityLabel = String(localized: "Message...")
        placeholder.text = editor.accessibilityLabel
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        placeholder.isUserInteractionEnabled = false
        placeholder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addButton.accessibilityLabel = String(localized: "Add Photo")
        sendButton.accessibilityLabel = String(localized: "Send")
        addButton.addAction(UIAction { [weak self] _ in
            guard let self, addButton.isEnabled else { return }
            onPick?(slots)
        }, for: .touchUpInside)
        sendButton.addAction(UIAction { [weak self] _ in self?.send() }, for: .touchUpInside)
        surface.translatesAutoresizingMaskIntoConstraints = false
        barContainer.addSubview(surface)
        let bar = barContainer
        for child in [editor, placeholder, addButton, sendButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(child)
        }
        let hit = UnifiedComposerMetrics.hitTargetSize
        let padding = UnifiedComposerMetrics.fieldVerticalPadding
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            surface.topAnchor.constraint(equalTo: bar.topAnchor),
            surface.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stripHeight,
            thumbnails.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor),
            thumbnails.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor),
            thumbnails.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor),
            thumbnails.bottomAnchor.constraint(equalTo: strip.contentLayoutGuide.bottomAnchor),
            thumbnails.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor),
            barHeight,
            addButton.widthAnchor.constraint(equalToConstant: hit),
            addButton.heightAnchor.constraint(equalToConstant: hit),
            addButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 2),
            addButton.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -1),
            sendButton.widthAnchor.constraint(equalToConstant: hit),
            sendButton.heightAnchor.constraint(equalToConstant: hit),
            sendButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -1),
            sendButton.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -1),
            editor.leadingAnchor.constraint(equalTo: addButton.trailingAnchor),
            editor.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -4),
            editor.topAnchor.constraint(equalTo: bar.topAnchor, constant: padding),
            editor.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -padding),
            placeholder.leadingAnchor.constraint(equalTo: editor.leadingAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: editor.trailingAnchor),
            placeholder.centerYAnchor.constraint(equalTo: editor.centerYAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: ChatComposerView, _) in
            self.updateFont()
        }
        updateFont()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applySurface(reduceTransparency: Bool) {
        guard reducedTransparency != reduceTransparency else { return }
        reducedTransparency = reduceTransparency
        surface.apply(.init(
            shape: .fixed(UnifiedComposerMetrics.collapsedCornerRadius),
            interactive: true,
            reduceTransparency: reduceTransparency,
            fallbackBlur: .systemMaterial,
            reducedBackground: .secondarySystemBackground
        ))
    }

    private func updateFont() {
        editor.font = UIKitFeedFont.font(for: .messageBody, traitCollection: traitCollection)
        placeholder.font = editor.font
        resizeEditor()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if editor.bounds.width != lastWidth { resizeEditor() }
    }

    private func resizeEditor() {
        lastWidth = editor.bounds.width
        let line = ceil(editor.font?.lineHeight ?? 20)
        let minimum = UnifiedComposerMetrics.barMinHeight - 2 * UnifiedComposerMetrics.fieldVerticalPadding
        let inset = max(0, (minimum - line) / 2)
        if editor.textContainerInset.top != inset {
            editor.textContainerInset = UIEdgeInsets(top: inset, left: 0, bottom: inset, right: 0)
        }
        let size = CGSize(width: lastWidth, height: .greatestFiniteMagnitude)
        let fit = lastWidth > 0 ? ceil(editor.sizeThatFits(size).height) : line
        let height = max(minimum, line, min(fit, line * 4 + 2 * inset))
        barHeight.constant = height + 2 * UnifiedComposerMetrics.fieldVerticalPadding
        editor.isScrollEnabled = fit > height
    }

    func textViewDidChange(_ textView: UITextView) {
        submission.draftDidChange()
        placeholder.isHidden = !editor.text.isEmpty
        resizeEditor()
        sendButton.isEnabled = canSend
        sendButton.tintColor = canSend || submission.isSending ? .biliAccent : .tertiaryLabel
    }

    private func refresh() {
        // End the active text-input session before changing editability or
        // clearing its selection on sign-out and teardown.
        if !isAuthenticated && editor.isFirstResponder { editor.resignFirstResponder() }
        if editor.isEditable != isAuthenticated { editor.isEditable = isAuthenticated }
        placeholder.isHidden = !editor.text.isEmpty
        thumbnails.isUserInteractionEnabled = !submission.isSending
        addButton.isEnabled = isAuthenticated && !submission.isSending && preparing == nil && slots > 0
        var add = UIButton.Configuration.plain()
        add.showsActivityIndicator = preparing != nil
        add.image = UIImage(systemName: photos.isEmpty ? "photo" : "photo.fill")
        addButton.configuration = add
        addButton.tintColor = photos.isEmpty ? .secondaryLabel : .biliAccent
        var send = UIButton.Configuration.plain()
        send.contentInsets = .zero
        send.showsActivityIndicator = submission.isSending
        send.image = UIImage(systemName: "arrow.up.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30))
        sendButton.configuration = send
        sendButton.isEnabled = canSend
        sendButton.tintColor = canSend || submission.isSending ? .biliAccent : .tertiaryLabel
    }

    @discardableResult
    func stage(_ providers: [CommentUploadImage.SendableProvider]) -> Task<Void, Never>? {
        guard isAuthenticated, !submission.isSending, preparing == nil, !providers.isEmpty, slots > 0 else { return nil }
        let selection = providers.prefix(slots)
        preparing = Task { [weak self] in
            for provider in selection {
                guard !Task.isCancelled else { return }
                do {
                    let data = try await CommentUploadImage.read(provider)
                    try Task.checkCancellation()
                    let work = Task.detached(priority: .userInitiated) { try ChatPhoto.prepare(data) }
                    let photo = try await withTaskCancellationHandler {
                        try await work.value
                    } onCancel: { work.cancel() }
                    try Task.checkCancellation()
                    self?.append(photo)
                } catch {
                    self?.report(error)
                }
            }
            guard !Task.isCancelled else { return }
            self?.preparing = nil
            self?.refresh()
        }
        refresh()
        return preparing
    }

    private func append(_ photo: ChatPhoto) {
        photos.append(photo)
        let tile = UIButton(type: .custom)
        tile.accessibilityLabel = String(localized: "Remove Photo")
        tile.setBackgroundImage(photo.preview, for: .normal)
        tile.layer.cornerRadius = AppRadius.thumbnail
        tile.clipsToBounds = true
        tile.contentHorizontalAlignment = .trailing
        tile.contentVerticalAlignment = .top
        let symbol = UIImage.SymbolConfiguration(paletteColors: [.white, .black.withAlphaComponent(0.68)])
        tile.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: symbol), for: .normal)
        tile.widthAnchor.constraint(equalToConstant: 72).isActive = true
        tile.addAction(UIAction { [weak self, id = photo.id] _ in
            guard let self, !submission.isSending else { return }
            remove(id)
        }, for: .touchUpInside)
        thumbnails.addArrangedSubview(tile)
        strip.isHidden = false
        refresh()
    }

    private func remove(_ id: UUID) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        photos.remove(at: index)
        thumbnails.arrangedSubviews[index].removeFromSuperview()
        strip.isHidden = photos.isEmpty
        refresh()
    }

    @discardableResult
    func send() -> Task<Void, Never>? {
        guard canSend, let sendMessage, let sendImage, let attempt = submission.begin() else { return nil }
        let draft = text
        let batch = photos
        refresh()
        sending = Task { [weak self] in
            defer {
                if let self, submission.finish(attempt) {
                    sending = nil
                    refresh()
                }
            }
            do {
                try Task.checkCancellation()
                if !draft.isEmpty {
                    try await sendMessage(draft)
                    try Task.checkCancellation()
                    if let self, submission.canApply(attempt) {
                        editor.text = ""
                        textViewDidChange(editor)
                    }
                }
                // Commit each successful part separately so retries never replay its predecessors.
                for photo in batch {
                    try Task.checkCancellation()
                    try await sendImage(photo.jpegData, photo.width, photo.height)
                    try Task.checkCancellation()
                    self?.remove(photo.id)
                }
            } catch {
                self?.report(error)
            }
        }
        return sending
    }

    private func report(_ error: Error) {
        guard !Task.isCancelled, !(error is CancellationError), (error as? BiliError)?.isCancellation != true,
              (error as? URLError)?.code != .cancelled else { return }
        onFailure?(error.localizedDescription)
    }

    func reset() {
        isAuthenticated = false
        preparing?.cancel()
        preparing = nil
        sending?.cancel()
        sending = nil
        submission = CommentComposerSubmission()
        editor.text = ""
        editor.undoManager?.removeAllActions(withTarget: editor)
        photos.removeAll()
        thumbnails.arrangedSubviews.forEach { $0.removeFromSuperview() }
        strip.isHidden = true
        resizeEditor()
        refresh()
    }
}
