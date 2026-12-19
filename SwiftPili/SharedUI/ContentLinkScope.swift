import Observation
import SwiftUI
import UIKit

private struct ContentLinkContextKey: EnvironmentKey {
    static let defaultValue: ContentLinkContext? = nil
}

private struct ContentLinkHandoffKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var contentLinkContext: ContentLinkContext? {
        get { self[ContentLinkContextKey.self] }
        set { self[ContentLinkContextKey.self] = newValue }
    }
    var contentLinkDefersToParent: Bool {
        get { self[ContentLinkHandoffKey.self] }
        set { self[ContentLinkHandoffKey.self] = newValue }
    }
}

extension View {
    func contentLinks(
        presentsFeedback: Bool = true,
        handlesURLs: Bool = true,
        isCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
        beforeNavigate: @escaping @MainActor @Sendable () -> Void = {}
    ) -> some View {
        modifier(ContentLinkScope(presentsFeedback: presentsFeedback, handlesURLs: handlesURLs,
                                  isCurrent: isCurrent, beforeNavigate: beforeNavigate))
    }

    func contentLinkFeedback(
        controller: ContentLinkController,
        scopeID: UUID,
        isEnabled: Bool = true,
        bottomPadding: CGFloat = 0
    ) -> some View {
        modifier(ContentLinkFeedbackModifier(
            controller: controller,
            scopeID: scopeID,
            isEnabled: isEnabled,
            bottomPadding: bottomPadding
        ))
    }
}

private struct ContentLinkScope: ViewModifier {
    let presentsFeedback: Bool
    let handlesURLs: Bool
    let isCurrent: @MainActor @Sendable () -> Bool
    let beforeNavigate: @MainActor @Sendable () -> Void
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.contentLinkContext) private var parentContext
    @Environment(\.openURL) private var upstream
    @Environment(\.contentLinkDefersToParent) private var defersToParent
    @State private var lifetime = ContentLinkLifetime()

    func body(content: Content) -> some View {
        let own = lifetime.capture().guarded(by: isCurrent).preparingNavigation(beforeNavigate)
        let origin = parentContext?.joining(own, presentsFeedback: presentsFeedback) ?? own
        content
            .environment(\.contentLinkContext, origin)
            .environment(\.openURL, OpenURLAction { url in
                if handlesURLs, !defersToParent, BiliURLParser.handlesContent(url) {
                    return coordinator.openContentURL(url, context: origin)
                }
                coordinator.contentLinks.cancel()
                guard origin.isCurrent() else { return .discarded }
                upstream(url)
                return .handled
            })
            .contentLinkFeedback(
                controller: coordinator.contentLinks,
                scopeID: origin.presentationID,
                isEnabled: presentsFeedback
            )
            .onAppear { lifetime.activate() }
            .onDisappear {
                lifetime.deactivate()
                coordinator.contentLinks.cancel(lifetimeID: lifetime.id)
            }
    }
}

private struct ContentLinkFeedbackModifier: ViewModifier {
    let controller: ContentLinkController
    let scopeID: UUID
    let isEnabled: Bool
    let bottomPadding: CGFloat
    @AppMotion private var motion

    func body(content: Content) -> some View {
        content.overlay {
            if isEnabled {
                ContentLinkFeedback(controller: controller, scopeID: scopeID,
                                    bottomPadding: bottomPadding, reducesMotion: motion.reducesGeometry)
            }
        }
    }
}

@MainActor
struct ContentLinkFeedback: UIViewControllerRepresentable {
    let controller: ContentLinkController
    let bottomPadding: CGFloat
    let reducesMotion: Bool
    private let snapshot: ContentLinkController.Presentation?

    init(controller: ContentLinkController, scopeID: UUID, bottomPadding: CGFloat, reducesMotion: Bool) {
        self.controller = controller
        self.bottomPadding = bottomPadding
        self.reducesMotion = reducesMotion
        // Read during the SwiftUI update, then revalidate after UIKit transitions and before actions.
        snapshot = controller.presentation.flatMap { $0.scopeID == scopeID ? $0 : nil }
    }

    var current: ContentLinkController.Presentation? {
        guard let snapshot, controller.presentation == snapshot else { return nil }
        return snapshot
    }

    func makeUIViewController(context: Context) -> ContentLinkFeedbackController {
        ContentLinkFeedbackController()
    }

    func updateUIViewController(_ page: ContentLinkFeedbackController, context: Context) {
        page.update(self)
    }

    static func dismantleUIViewController(_ page: ContentLinkFeedbackController, coordinator: ()) {
        page.update(nil)
    }
}

final class ContentLinkFeedbackController: UIViewController {
    private struct Binding {
        let links: ContentLinkController
        let context: ContentLinkContext
        let centers: [AppNoticeCenter]
        let padding: CGFloat
        let isRoot: Bool
    }

    private var binding: Binding?
    private var hostID: UUID?
    private var revision = 0
    private var noticeAlert: ToastMessage?
    private var displayedNotice: UUID?
    private var toast: NativeToastView?
    private var rootToast: (id: UUID, banner: NativeToastView, bottom: NSLayoutConstraint)?

    func mount(on page: UIViewController, notices: AppNoticeCenter, links: ContentLinkController,
               context: ContentLinkContext, bottomPadding: CGFloat = 0) {
        mount(on: page, notices: notices, links: links, context: context, bottomPadding: bottomPadding, isRoot: false)
    }

    func mountRoot(on page: UIViewController, notices: AppNoticeCenter, links: ContentLinkController,
                   context: ContentLinkContext, bottomPadding: CGFloat) {
        mount(on: page, notices: notices, links: links, context: context, bottomPadding: bottomPadding, isRoot: true)
    }

    private func mount(on page: UIViewController, notices: AppNoticeCenter, links: ContentLinkController,
                       context: ContentLinkContext, bottomPadding: CGFloat, isRoot: Bool) {
        if parent !== page {
            detach()
            page.addChild(self)
            view.frame = page.view.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            page.view.addSubview(view)
            didMove(toParent: page)
        }
        let centers = notices === AppNoticeCenter.shared ? [notices] : [notices, .shared]
        if binding?.centers.first !== notices || binding?.isRoot != isRoot ||
            (!isRoot && binding?.context.presentationID != context.presentationID) {
            stopObserving()
        }
        binding = Binding(links: links, context: context, centers: centers, padding: bottomPadding, isRoot: isRoot)
        if isRoot { page.view.bringSubviewToFront(view) }
        if page.viewIfLoaded?.window != nil, page.transitionCoordinator == nil { visible = true }
        observeFeedback()
    }

    func detach() {
        visible = false
        stopObserving()
        binding = nil
        guard parent != nil else { return }
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
    }

    private func stopObserving() {
        revision &+= 1
        if let hostID, let binding {
            for center in binding.centers { center.unregisterHost(hostID) }
        }
        hostID = nil
        removeToasts()
        rootToast = nil
        toast = nil
        noticeAlert = nil
        update(nil)
    }

    private func removeToasts(except current: NativeToastView? = nil) {
        for case let banner as NativeToastView in viewIfLoaded?.subviews ?? [] {
            guard banner !== current else { continue }
            banner.layer.removeAllAnimations()
            banner.configure(nil)
            banner.removeFromSuperview()
        }
    }

    private func observeFeedback() {
        guard let binding, visible || binding.isRoot, viewIfLoaded?.window != nil else { return }
        revision &+= 1
        let token = revision
        let id = hostID ?? UUID()
        if hostID == nil {
            hostID = id
            for center in binding.centers { center.registerHost(id, view: view) }
        }
        let (message, error, link) = withObservationTracking {
            let message = binding.centers.first { $0.messageHostID == id }?.message
            let error = binding.centers.first { $0.alertHostID == id }?.alert
            let link = binding.context.isCurrent() ? ContentLinkFeedback(
                controller: binding.links, scopeID: binding.context.presentationID,
                bottomPadding: binding.padding, reducesMotion: AppMotionPreferences.current.reducesGeometry
            ) : nil
            return (message, error, link)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.revision == token else { return }
                self.observeFeedback()
            }
        }
        noticeAlert = error
        update(link)
        if binding.isRoot {
            updateRootToast(capsule == nil ? message : nil, padding: binding.padding)
            return
        }
        toast?.removeFromSuperview()
        if let message, capsule == nil {
            let banner = toast ?? NativeToastView(effect: nil)
            toast = banner
            banner.configure(message)
            banner.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(banner)
            let safe = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                banner.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                banner.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: AppSpacing.l),
                banner.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -AppSpacing.l),
                banner.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -AppSpacing.m - binding.padding)
            ])
        } else {
            toast?.configure(nil)
            toast = nil
        }
    }

    private func updateRootToast(_ message: ToastMessage?, padding: CGFloat) {
        let inset = -AppSpacing.m - padding
        if rootToast?.id == message?.id {
            rootToast?.bottom.constant = inset
            return
        }

        let outgoing = rootToast?.banner
        // Only the current banner participates in the next crossfade.
        removeToasts(except: outgoing)
        rootToast = nil
        let reduced = AppMotionPreferences.current.reducesGeometry
        let replacing = outgoing != nil && message != nil
        let offset = reduced || replacing ? CGAffineTransform.identity :
            CGAffineTransform(translationX: 0, y: AppSpacing.l)
        if let message {
            let banner = NativeToastView(effect: nil)
            banner.configure(message)
            banner.translatesAutoresizingMaskIntoConstraints = false
            banner.alpha = 0
            view.addSubview(banner)
            let safe = view.safeAreaLayoutGuide
            let bottom = banner.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: inset)
            rootToast = (message.id, banner, bottom)
            NSLayoutConstraint.activate([
                banner.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                banner.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: AppSpacing.l),
                banner.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -AppSpacing.l),
                bottom
            ])
            view.layoutIfNeeded()
            banner.transform = offset
        }

        let incoming = rootToast?.banner
        let duration = reduced ? AppMotionPolicy.duration(for: .control, reduceMotion: true) : 0.3
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            [weak incoming, weak outgoing] in
            incoming?.alpha = 1
            incoming?.transform = .identity
            outgoing?.alpha = 0
            outgoing?.transform = offset
        } completion: { [weak outgoing] _ in
            outgoing?.configure(nil)
            outgoing?.removeFromSuperview()
        }
    }

    private typealias Presentation = ContentLinkController.Presentation
    private var feedback: ContentLinkFeedback?
    private var currentFeedback: ContentLinkFeedback? {
        guard binding?.context.isCurrent() != false else { return nil }
        return feedback
    }
    private var capsule: ContentLinkLoadingCapsule?
    private var alert: UIAlertController?
    private var displayed: Presentation?
    private var visible = false
    private var transitioning = false
    private var pendingRetry: Task<Void, Never>?

    override func loadView() {
        let overlay = ContentLinkOverlayView()
        overlay.windowChanged = { [weak self] attached in
            guard let self, self.binding?.isRoot == true else { return }
            if attached {
                self.observeFeedback()
            } else {
                self.visible = false
                self.stopObserving()
            }
        }
        view = overlay
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        observeFeedback()
        reconcileAlert()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        visible = false
        // Like AppNoticeHostProbe, keep root notices registered through temporary covers.
        if binding?.isRoot == false { stopObserving() }
        reconcileAlert()
    }

    func update(_ feedback: ContentLinkFeedback?) {
        self.feedback = feedback
        let state = feedback?.current
        if let capsule, capsule.requestID != state?.id || state?.status != .loading {
            self.capsule = nil
            capsule.isUserInteractionEnabled = false
            capsule.setVisible(false, animated: feedback != nil && view.window != nil,
                               reducesMotion: feedback?.reducesMotion ?? true)
        }
        if let feedback, let state, state.status == .loading {
            if let capsule {
                capsule.bottom.constant = -(AppSpacing.m + feedback.bottomPadding)
            } else {
                let capsule = ContentLinkLoadingCapsule(requestID: state.id) { [weak self] in
                    guard let feedback = self?.currentFeedback, feedback.current == state else { return }
                    feedback.controller.cancel(requestID: state.id)
                }
                self.capsule = capsule
                capsule.attach(to: view, bottomPadding: feedback.bottomPadding)
                capsule.setVisible(true, animated: view.window != nil, reducesMotion: feedback.reducesMotion)
            }
        }
        reconcileAlert()
    }

    private func reconcileAlert() {
        pendingRetry?.cancel()
        pendingRetry = nil
        guard !transitioning else { return }
        let state = visible && viewIfLoaded?.window != nil ? currentFeedback?.current : nil
        let desired = state?.status == .loading ? nil : state
        let notice = visible && desired == nil ? noticeAlert : nil
        if alert?.presentingViewController == nil {
            alert = nil
            displayed = nil
            displayedNotice = nil
        }
        guard desired != displayed || notice?.id != displayedNotice else { return }

        // A cover, interactive pop or UIKit's automatic action dismissal can still be in flight.
        if let transition = alert?.transitionCoordinator ?? presentedViewController?.transitionCoordinator ?? transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { _ in
               Task { @MainActor in self.finishTransition() }
           }) {
            transitioning = true
            return
        }
        if let alert {
            guard !alert.isBeingDismissed, alert.presentedViewController == nil else {
                retryWhenAvailable()
                return
            }
            transitioning = true
            alert.dismiss(animated: visible && feedback?.reducesMotion == false) { [weak self] in self?.finishTransition() }
            return
        }
        guard desired != nil || notice != nil, !isBeingDismissed else { return }
        guard presentedViewController == nil, !isBeingPresented else {
            retryWhenAvailable()
            return
        }
        let alert: UIAlertController
        if let desired, let linkAlert = makeAlert(for: desired) {
            alert = linkAlert
        } else if let notice, let id = hostID {
            alert = UIAlertController(title: String(localized: "Operation Failed"), message: notice.text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel) { [weak self] _ in
                guard let self, self.hostID == id, let binding = self.binding else { return }
                for center in binding.centers where center.alertHostID == id { center.dismissAlert(id: notice.id) }
            })
        } else { return }
        self.alert = alert
        displayedNotice = notice?.id
        displayed = desired
        transitioning = true
        // Keep the owner alive through presentation so dismantling mid-animation also removes the alert.
        present(alert, animated: feedback?.reducesMotion == false) { self.finishTransition() }
    }

    // Non-fullscreen sheets can dismiss without another viewDidAppear on this controller.
    private func retryWhenAvailable() {
        pendingRetry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.pendingRetry = nil
            self?.reconcileAlert()
        }
    }

    private func finishTransition() {
        transitioning = false
        reconcileAlert()
    }

    func makeAlert(for state: ContentLinkController.Presentation) -> UIAlertController? {
        let alert: UIAlertController
        switch state.status {
        case .loading:
            return nil
        case .failed(let message):
            alert = UIAlertController(title: String(localized: "Unable to Open Link"),
                                      message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { [weak self] _ in
                guard let feedback = self?.currentFeedback, feedback.current == state else { return }
                feedback.controller.retry(state.id)
            })
        case .unsupported:
            alert = UIAlertController(title: String(localized: "Link Unavailable"),
                                      message: String(localized: "This link cannot be opened in SwiftPili."),
                                      preferredStyle: .alert)
        }
        if BiliLinkHostPolicy.isSupportedScheme(state.pageURL.scheme) {
            alert.addAction(UIAlertAction(title: String(localized: "Open Original Page"), style: .default) { [weak self] _ in
                guard let feedback = self?.currentFeedback, feedback.current == state else { return }
                feedback.controller.openPage(state.id)
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in
            guard let feedback = self?.currentFeedback, feedback.current == state else { return }
            feedback.controller.cancel(requestID: state.id)
        })
        return alert
    }
}

private final class ContentLinkOverlayView: UIView {
    var windowChanged: ((Bool) -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        windowChanged?(window != nil)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

private final class ContentLinkLoadingCapsule: UIView {
    let requestID: UUID
    private let material = FloatingControlMaterial()
    private(set) var bottom: NSLayoutConstraint!

    init(requestID: UUID, cancel: @escaping @MainActor () -> Void) {
        self.requestID = requestID
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
        material.translatesAutoresizingMaskIntoConstraints = false
        addSubview(material)

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        spinner.startAnimating()
        let label = UILabel()
        label.text = String(localized: "Opening Link")
        label.numberOfLines = 2
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        label.adjustsFontForContentSizeCategory = true
        let button = UIButton(type: .system, primaryAction: UIAction { _ in cancel() })
        button.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        button.setPreferredSymbolConfiguration(.init(textStyle: .subheadline), forImageIn: .normal)
        button.tintColor = .secondaryLabel
        button.accessibilityLabel = String(localized: "Cancel")
        let stack = UIStackView(arrangedSubviews: [spinner, label, button])
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        material.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            material.leadingAnchor.constraint(equalTo: leadingAnchor),
            material.trailingAnchor.constraint(equalTo: trailingAnchor),
            material.topAnchor.constraint(equalTo: topAnchor),
            material.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        material.layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
    }

    func attach(to host: UIView, bottomPadding: CGFloat) {
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        let safe = host.safeAreaLayoutGuide
        bottom = bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -(AppSpacing.m + bottomPadding))
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -2 * AppSpacing.l),
            bottom,
        ])
    }

    func setVisible(_ visible: Bool, animated: Bool, reducesMotion: Bool) {
        guard animated else {
            if !visible { removeFromSuperview() }
            return
        }
        superview?.layoutIfNeeded()
        let offset = reducesMotion ? CGAffineTransform.identity : CGAffineTransform(translationX: 0, y: bounds.height)
        if visible {
            alpha = 0
            transform = offset
        }
        let changes = {
            self.alpha = visible ? 1 : 0
            self.transform = visible ? .identity : offset
        }
        let completion: (Bool) -> Void = { _ in
            if !visible { self.removeFromSuperview() }
        }
        if reducesMotion {
            UIView.animate(withDuration: AppMotionPolicy.duration(for: .control, reduceMotion: true), delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: changes, completion: completion)
        } else {
            UIView.animate(springDuration: 0.25, bounce: 0, initialSpringVelocity: 0, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: changes, completion: completion)
        }
    }
}
