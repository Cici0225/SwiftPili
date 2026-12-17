import UIKit

final class GIFStudioResult: UIStackView {
    let preview = UIImageView()
    let save = GIFStudioUI.button(String(localized: "Save to Photos"), icon: "photo.badge.arrow.down", primary: true)
    let copyButton = GIFStudioUI.button(String(localized: "Copy GIF"), icon: "doc.on.doc")
    let share = GIFStudioUI.button(String(localized: "Share GIF"), icon: "square.and.arrow.up")
    private let dimensions = GIFStudioUI.button("", icon: "aspectratio", small: true)
    private let frames = GIFStudioUI.button("", icon: "film.stack", small: true)
    private let bytes = GIFStudioUI.button("", icon: "doc", small: true)
    private(set) var displayedURL: URL?
    private weak var session: VideoGIFCreatorSession?

    override init(frame: CGRect) {
        super.init(frame: frame)
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        preview.layer.cornerRadius = 14
        preview.layer.cornerCurve = .continuous
        preview.layer.borderWidth = 1
        preview.layer.borderColor = UIColor.label.withAlphaComponent(0.14).cgColor
        preview.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: UIImageView, _) in
            view.layer.borderColor = UIColor.label.withAlphaComponent(0.14).resolvedColor(with: view.traitCollection).cgColor
        }
        axis = .vertical
        spacing = 10
        let metadata = GIFStudioUI.stack([dimensions, frames, bytes])
        for chip in [dimensions, frames, bytes] {
            chip.isUserInteractionEnabled = false
            chip.accessibilityTraits = .staticText
            chip.configuration?.background.backgroundColor = .secondarySystemGroupedBackground
            chip.configuration?.contentInsets = .init(top: 7, leading: 10, bottom: 7, trailing: 10)
        }
        let header = GIFStudioUI.stack([metadata], vertical: true)
        header.alignment = .center
        addArrangedSubview(header)
        setCustomSpacing(14, after: header)
        addArrangedSubview(save)
        let row = GIFStudioUI.stack([copyButton, share])
        row.distribution = .fillEqually
        addArrangedSubview(row)
        save.addAction(UIAction { [weak self] _ in
            guard let self, let result = current else { return }
            session?.saveGIFToPhotos(result)
        }, for: .primaryActionTriggered)
        copyButton.addAction(UIAction { [weak self] _ in
            guard let self, let result = current else { return }
            session?.copyGIFToPasteboard(result)
        }, for: .primaryActionTriggered)
        share.addAction(UIAction { [weak self] _ in
            guard let self, let result = current, share.window != nil else { return }
            ActivitySharePresenter.present(items: [result.fileURL], sourceView: share)
        }, for: .primaryActionTriggered)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var current: GeneratedGIFResult? {
        guard let result = session?.generatedResult, result.fileURL == displayedURL else { return nil }
        return result
    }

    func configure(_ result: GeneratedGIFResult, session: VideoGIFCreatorSession) {
        self.session = session
        save.isEnabled = !session.isSavingToPhotos
        save.configuration?.showsActivityIndicator = session.isSavingToPhotos
        guard result.fileURL != displayedURL else { return }
        displayedURL = result.fileURL
        dimensions.configuration?.title = "\(Int(result.pixelSize.width)) x \(Int(result.pixelSize.height))"
        frames.configuration?.title = String(format: String(localized: "%lld frames"), Int64(result.frameCount))
        bytes.configuration?.title = VideoGIFCreatorSession.formatByteCount(result.fileSizeBytes)
        preview.stopAnimating()
        if let decoded = VideoGIFCreatorEngine.decodeAnimatedGIFPreview(from: result.data) {
            preview.image = UIImage.animatedImage(with: decoded.frames, duration: decoded.totalDuration)
            preview.startAnimating()
        } else {
            preview.image = UIImage(data: result.data)
        }
    }

    func detach() {
        session = nil
        displayedURL = nil
        preview.stopAnimating()
        preview.image = nil
    }
}
