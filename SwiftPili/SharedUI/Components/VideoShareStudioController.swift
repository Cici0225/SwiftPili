import Photos
import UIKit

@MainActor
struct VideoShareStudioServices {
    var render: @MainActor (ShareCardRenderer.Request) async throws -> UIImage = { try await ShareCardRenderer.prepare($0) }
    var present: @MainActor (UIActivityItemSource, @escaping (Bool) -> Void) -> Void = { source, finish in
        ActivitySharePresenter.present(items: [source], onFinish: finish)
    }
    var authorize: @MainActor (PHAccessLevel) async -> PHAuthorizationStatus = { await PHPhotoLibrary.requestAuthorization(for: $0) }
    var write: @MainActor (UIImage) async throws -> Void = { image in
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
    var copyImage: @MainActor (UIImage) -> Void = { UIPasteboard.general.image = $0 }
    var copyText: @MainActor (String) -> Void = { UIPasteboard.general.string = $0 }
}

final class VideoShareStudioController: UIViewController {
    let studio = VideoShareStudioView()
    private let services: VideoShareStudioServices
    private let defaults: UserDefaults
    private var payload: VideoSharePayload
    private var onShared: (() -> Void)?
    private var onClose: (() -> Void)?
    private var style: ShareCardStyle = .ambientDark
    private var includesDescription = true
    private var hasDescription = false
    private var accent: UIColor = .clear
    private(set) var renderTask: Task<Void, Never>?
    private(set) var saveTask: Task<Void, Never>?
    private var saveID: UUID?
    private var toastTask: Task<Void, Never>?
    private var savedTask: Task<Void, Never>?

    init(payload: VideoSharePayload, defaults: UserDefaults = .standard, services: VideoShareStudioServices = .init()) {
        self.payload = payload
        self.defaults = defaults
        self.services = services
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() { view = studio }

    override func viewDidLoad() {
        super.viewDidLoad()
        studio.close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        studio.videoID.addAction(UIAction { [weak self] _ in
            guard let self, !self.payload.bvid.isEmpty else { return }
            self.copyID(self.payload.bvid)
        }, for: .touchUpInside)
        for (button, choice) in zip(studio.styles, ShareCardStyle.allCases) {
            button.addAction(UIAction { [weak self] _ in
                guard let self, self.style != choice else { return }
                self.impact()
                self.defaults.set(choice.rawValue, forKey: "share_card_style")
                self.refresh()
            }, for: .touchUpInside)
        }
        studio.intro.addAction(UIAction { [weak self] _ in
            guard let self, !self.studio.intro.isHidden else { return }
            self.impact()
            self.defaults.set(!self.includesDescription, forKey: "share_card_includes_desc")
            self.refresh()
        }, for: .touchUpInside)
        studio.sharePoster.addAction(UIAction { [weak self] _ in self?.sharePoster() }, for: .touchUpInside)
        studio.shareLink.addAction(UIAction { [weak self] _ in self?.shareLink() }, for: .touchUpInside)
        studio.savePoster.addAction(UIAction { [weak self] _ in self?.savePoster() }, for: .touchUpInside)
        studio.copyPoster.addAction(UIAction { [weak self] _ in self?.copyPoster() }, for: .touchUpInside)
        studio.copyLink.addAction(UIAction { [weak self] _ in self?.copyLink() }, for: .touchUpInside)
        studio.preview.posterMenu = { [weak self] in self?.posterMenu() }
        studio.configureID(payload.bvid, menu: identifierMenu())
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (page: VideoShareStudioController, _) in
            page.refresh()
        }
        refresh()
    }

    func update(payload: VideoSharePayload, onShared: (() -> Void)?, onClose: @escaping () -> Void) {
        self.onShared = onShared
        self.onClose = onClose
        // The portrait player rebuilds payloads with new UUIDs for the same video.
        let changedVideo = self.payload.bvid != payload.bvid || self.payload.aid != payload.aid
        self.payload = payload
        guard isViewLoaded else { loadViewIfNeeded(); return }
        if changedVideo {
            cancelUpdates()
            studio.updatePoster(nil, rendering: true)
            studio.configureID(payload.bvid, menu: identifierMenu())
        }
        refresh()
    }

    private func refresh() {
        let selection = ShareCardStyle(rawValue: defaults.string(forKey: "share_card_style") ?? "") ?? .ambientDark
        let include = defaults.object(forKey: "share_card_includes_desc") as? Bool ?? true
        let color = UIColor.biliAccent.resolvedColor(with: studio.traitCollection)
        let description = payload.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = !description.isEmpty && description != "-"
        guard renderTask == nil || style != selection || includesDescription != include || accent != color
            || hasDescription != available else { return }
        style = selection
        includesDescription = include
        hasDescription = available
        accent = color
        studio.configureStyle(selection, includesDescription: include, hasDescription: available)
        studio.sharePoster.configuration?.baseBackgroundColor = color
        let request = ShareCardRenderer.Request(
            coverURL: payload.coverURL, avatarURL: payload.avatarURL, title: payload.title,
            uploader: payload.uploader, description: payload.description, bvid: payload.bvid,
            durationSeconds: payload.durationSeconds, viewCount: payload.viewCount, likeCount: payload.likeCount,
            isPortraitCover: payload.isPortraitCover, linkURL: payload.shareURLString, linkDisplay: payload.linkDisplay,
            accent: color, style: selection, includesDescription: include
        )
        renderTask?.cancel()
        studio.updatePoster(studio.preview.poster.image, rendering: true)
        renderTask = Task { [weak self, render = services.render] in
            guard !Task.isCancelled else { return }
            let image = try? await render(request)
            guard let self, !Task.isCancelled else { return }
            self.studio.updatePoster(image ?? self.studio.preview.poster.image, rendering: false)
        }
    }

    private func identifierMenu() -> UIMenu? {
        var actions: [UIAction] = []
        if !payload.bvid.isEmpty {
            actions.append(UIAction(title: String(localized: "Copy BV ID"), image: UIImage(systemName: "doc.on.doc")) {
                [weak self, bvid = payload.bvid] _ in self?.copyID(bvid)
            })
        }
        if payload.aid > 0 {
            actions.append(UIAction(title: String(localized: "Copy AV ID"), image: UIImage(systemName: "number")) {
                [weak self, aid = payload.aid] _ in self?.copyID("av\(aid)")
            })
        }
        return actions.isEmpty ? nil : UIMenu(children: actions)
    }

    private func posterMenu() -> UIMenu? {
        guard studio.preview.poster.image != nil else { return nil }
        return UIMenu(children: [
            UIAction(title: String(localized: "Share Poster"), image: UIImage(systemName: ContentActionKind.share.symbol())) {
                [weak self] _ in self?.sharePoster()
            },
            UIAction(title: String(localized: "Save Poster"), image: UIImage(systemName: "arrow.down.to.line")) {
                [weak self] _ in self?.savePoster()
            },
            UIAction(title: String(localized: "Copy Poster"), image: UIImage(systemName: "photo.on.rectangle")) {
                [weak self] _ in self?.copyPoster()
            },
        ])
    }

    private func sharePoster() {
        guard let image = studio.preview.poster.image else { return }
        presentShare(SwiftPiliPosterActivityItemSource(image: image, title: payload.title, accent: accent))
    }

    private func shareLink() {
        guard let url = URL(string: payload.shareURLString) else { return }
        presentShare(SwiftPiliLinkActivityItemSource(url: url, title: payload.title, uploader: payload.uploader,
                                                     previewImage: studio.preview.poster.image, accent: accent))
    }

    private func presentShare(_ source: UIActivityItemSource) {
        services.present(source) { [onShared] completed in
            if completed { onShared?() }
        }
    }

    private func copyID(_ id: String) {
        services.copyText(id)
        impact()
        showToast(String(localized: "Copied"))
    }

    private func copyLink() {
        services.copyText(payload.shareURLString)
        didCopy(String(localized: "Link copied"))
    }

    private func copyPoster() {
        guard let image = studio.preview.poster.image else { return }
        services.copyImage(image)
        didCopy(String(localized: "Copied"))
    }

    private func didCopy(_ message: String) {
        impact()
        showToast(message)
        onShared?()
    }

    private func savePoster() {
        guard let image = studio.preview.poster.image, saveTask == nil else { return }
        let id = UUID()
        saveID = id
        saveTask = Task { [weak self, services, onShared] in
            defer { if self?.saveID == id { self?.saveTask = nil } }
            let status = await services.authorize(.addOnly)
            guard status == .authorized || status == .limited else {
                if self?.saveID == id { self?.showToast(String(localized: "Photo Library permission required"), style: .error) }
                return
            }
            do {
                try await services.write(image)
                // A committed save belongs to the video that initiated it, even after dismissal.
                if self?.saveID == id { self?.didSave() }
                onShared?()
            } catch {
                if self?.saveID == id { self?.showToast(error.localizedDescription, style: .error) }
            }
        }
    }

    private func didSave() {
        impact()
        studio.setSaved(true)
        showToast(String(localized: "Saved to Photos"))
        savedTask?.cancel()
        savedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { self?.studio.setSaved(false) }
        }
    }

    private func impact() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }

    private func showToast(_ text: String, style: ToastMessage.Style = .success) {
        toastTask?.cancel()
        studio.toast.configure(ToastMessage(text: text, style: style))
        let toast = studio.toast
        let reduced = AppMotionPreferences.current.reducesGeometry
        let offset = reduced ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: 48)
        if toast.isHidden {
            toast.alpha = 0
            toast.transform = offset
            toast.isHidden = false
        }
        UIView.animate(withDuration: reduced ? 0.16 : 0.28, delay: 0, options: .beginFromCurrentState) {
            toast.alpha = 1
            toast.transform = .identity
        }
        toastTask = Task { [weak toast] in
            try? await Task.sleep(for: .seconds(2))
            guard let toast, !Task.isCancelled else { return }
            UIView.animate(withDuration: reduced ? 0.16 : 0.28) {
                toast.alpha = 0
                toast.transform = offset
            } completion: { _ in
                if toast.alpha == 0 { toast.isHidden = true }
            }
        }
    }

    private func cancelUpdates() {
        renderTask?.cancel()
        renderTask = nil
        saveID = nil
        saveTask = nil
        savedTask?.cancel()
        toastTask?.cancel()
        studio.toast.isHidden = true
        studio.setSaved(false)
    }

    func stop() {
        cancelUpdates()
        studio.isUserInteractionEnabled = false
        onShared = nil
        onClose = nil
    }
}
