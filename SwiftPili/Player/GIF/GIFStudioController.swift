import Observation
import UIKit

final class GIFStudioController: UIViewController {
    let session: VideoGIFCreatorSession
    let stage = GIFCropStage()
    let controls = GIFStudioControls()
    let result = GIFStudioResult()
    private let scroll = UIScrollView()
    private let toast = GIFStudioUI.button("", small: true)
    private var loadTask: Task<Void, Never>?
    private var started = false
    private var retired = false
    var close: (() -> Void)?

    init(session: VideoGIFCreatorSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "GIF Studio")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Close")) { [weak self] _ in
            self?.close?()
        })
        view.backgroundColor = .systemGroupedBackground
        view.tintColor = .biliAccent
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.delaysContentTouches = false
        view.addSubview(scroll)
        for child in [stage, controls, result.preview, result] { scroll.addSubview(child) }
        scroll.panGestureRecognizer.require(toFail: stage.pan)
        scroll.panGestureRecognizer.require(toFail: controls.timeline.pan)
        controls.retry.addAction(UIAction { [weak self] _ in self?.loadSource() }, for: .primaryActionTriggered)
        toast.isUserInteractionEnabled = false
        toast.alpha = 0
        toast.configuration?.background.backgroundColor = .black.withAlphaComponent(0.84)
        toast.configuration?.baseForegroundColor = .white
        toast.configuration?.contentInsets = .init(top: 10, leading: 16, bottom: 10, trailing: 16)
        toast.configuration?.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        view.addSubview(toast)
        observeContent()
        observePlayback()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started, !retired else { return }
        started = true
        session.handleAppear()
        loadSource()
    }

    private func loadSource() {
        guard !retired else { return }
        loadTask?.cancel()
        loadTask = Task { [session] in
            guard !Task.isCancelled else { return }
            await session.loadVideoSource()
        }
    }

    private func observeContent() {
        guard !retired else { return }
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeContent() }
        }
        updatePlayback(session.livePreviewController.currentTime)
    }

    // Keep the periodic AVPlayer observer out of the editor's layout and GIF decoding path.
    private func observePlayback() {
        guard !retired else { return }
        let time = withObservationTracking {
            session.livePreviewController.currentTime
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePlayback() }
        }
        updatePlayback(time)
    }

    private func updatePlayback(_ time: TimeInterval) {
        guard session.generatedResult == nil else { return }
        stage.updatePlayback(time)
        controls.timeline.updatePlayback(session.livePreviewController.hasBoundAsset ? time : nil)
    }

    func render() {
        guard !retired else { return }
        let showingResult = session.generatedResult != nil
        if stage.isHidden != showingResult {
            scroll.setContentOffset(.zero, animated: false)
            if showingResult {
                controls.detach()
                stage.detach()
                navigationItem.rightBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: String(localized: "Re-edit")) { [weak self] _ in
                    self?.reEdit()
                })
            } else {
                result.detach()
                navigationItem.rightBarButtonItem = nil
            }
        }
        stage.isHidden = showingResult
        controls.isHidden = showingResult
        result.preview.isHidden = !showingResult
        result.isHidden = !showingResult
        if let output = session.generatedResult {
            result.configure(output, session: session)
        } else {
            stage.configure(session)
            controls.configure(session)
        }
        updateToast()
        view.setNeedsLayout()
    }

    func reEdit() {
        guard !retired, session.generatedResult != nil else { return }
        session.returnToEditor()
    }

    private func updateToast() {
        let text = session.toastMessage
        let visible = text != nil
        if let text {
            toast.configuration?.title = text
            let error = session.toastIsError
            let image = UIImage(systemName: error ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            toast.configuration?.image = image?.withTintColor(error ? .systemOrange : .systemGreen, renderingMode: .alwaysOriginal)
        }
        guard visible != (toast.alpha > 0) else { return }
        if visible {
            toast.transform = CGAffineTransform(translationX: 0, y: -24)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.toast.alpha = visible ? 1 : 0
            self.toast.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: -24)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.safeAreaLayoutGuide.layoutFrame
        let viewport = scroll.bounds.size
        guard viewport.width > 32, viewport.height > 0 else { return }
        let width = viewport.width - 32
        let output = session.generatedResult
        let size = GIFStageLayoutMetrics.fittedStageSize(
            mediaSize: output?.pixelSize ?? session.naturalSize, availableWidth: width,
            maxStageHeight: GIFStageLayoutMetrics.maxStageHeight(forViewportSize: viewport, isResultMode: output != nil)
        )
        let media: UIView = output == nil ? stage : result.preview
        let panel: UIStackView = output == nil ? controls : result
        media.frame = CGRect(x: (viewport.width - size.width) / 2, y: 10, width: size.width, height: size.height)
        let fit = panel.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        panel.frame = CGRect(x: 16, y: media.frame.maxY + (output == nil ? 12 : 14), width: width, height: ceil(fit.height))
        scroll.contentSize = CGSize(width: viewport.width, height: panel.frame.maxY + 10)
        let toastSize = toast.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        toast.bounds.size = CGSize(width: min(width, toastSize.width), height: toastSize.height)
        toast.center = CGPoint(x: scroll.frame.midX, y: scroll.frame.minY + 12 + toastSize.height / 2)
    }

    func tearDown() {
        guard !retired else { return }
        retired = true
        loadTask?.cancel()
        loadTask = nil
        close = nil
        controls.detach()
        stage.detach()
        result.detach()
        session.handleDisappear()
    }
}
