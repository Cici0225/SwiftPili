import UIKit

@MainActor
final class PortraitFullscreenDetailsLinkFeedback {
    private var displayed: ContentLinkController.Presentation?
    private var capsule: UIVisualEffectView?
    private weak var alert: UIAlertController?

    func reset() {
        displayed = nil
        capsule?.removeFromSuperview()
        capsule = nil
        if let alert, !alert.isBeingDismissed { alert.dismiss(animated: false) }
        alert = nil
    }

    func update(controller: ContentLinkController, scope: UUID, host: UIViewController, animated: Bool) {
        guard let state = controller.presentation, state.scopeID == scope else {
            reset()
            return
        }
        guard displayed != state else { return }
        reset()
        let id = state.id
        switch state.status {
        case .loading:
            displayed = state
            let capsule = loadingCapsule { [weak controller] in controller?.cancel(requestID: id) }
            self.capsule = capsule
            let view = host.view!
            capsule.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(capsule)
            NSLayoutConstraint.activate([
                capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                capsule.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
                capsule.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -AppSpacing.m),
            ])
            if animated {
                capsule.alpha = 0
                capsule.transform = CGAffineTransform(translationX: 0, y: 24)
                UIView.animate(withDuration: 0.25) {
                    capsule.alpha = 1
                    capsule.transform = .identity
                }
            }
        case .failed, .unsupported:
            guard host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return }
            let alert: UIAlertController
            if case .failed(let reason) = state.status {
                alert = UIAlertController(title: String(localized: "Unable to Open Link"),
                                          message: reason, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { [weak controller] _ in
                    controller?.retry(id)
                })
            } else {
                alert = UIAlertController(title: String(localized: "Link Unavailable"),
                                          message: String(localized: "This link cannot be opened in SwiftPili."),
                                          preferredStyle: .alert)
            }
            if BiliLinkHostPolicy.isSupportedScheme(state.pageURL.scheme) {
                alert.addAction(UIAlertAction(title: String(localized: "Open Original Page"), style: .default) { [weak controller] _ in
                    controller?.openPage(id)
                })
            }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak controller] _ in
                controller?.cancel(requestID: id)
            })
            displayed = state
            self.alert = alert
            host.present(alert, animated: animated)
        }
    }

    private func loadingCapsule(cancel: @escaping () -> Void) -> UIVisualEffectView {
        let capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        capsule.layer.cornerCurve = .continuous
        capsule.layer.cornerRadius = 20
        capsule.clipsToBounds = true
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let label = UILabel()
        label.text = String(localized: "Opening Link")
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        let button = UIButton(type: .system, primaryAction: UIAction { _ in cancel() })
        button.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        button.tintColor = .secondaryLabel
        button.accessibilityLabel = String(localized: "Cancel")
        let stack = UIStackView(arrangedSubviews: [spinner, label, button])
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = capsule.contentView
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
        return capsule
    }
}
