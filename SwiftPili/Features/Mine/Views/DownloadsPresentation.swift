import UIKit

struct DownloadsIdentity: Hashable {
    let revision: UInt64
    let session: UUID

    @MainActor static var current: Self {
        Self(revision: AccountManager.shared.identityRevision, session: AuthManager.shared.sessionGeneration)
    }
}

@MainActor
enum DownloadsAlerts {
    static func unavailable(mutate: @escaping (Bool) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: String(localized: "Download unavailable"),
                                      message: String(localized: "Downloaded files are missing or corrupt."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Re-download"), style: .default) { _ in mutate(true) })
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { _ in mutate(false) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        return alert
    }

    static func failure(_ message: String, retry: (() -> Void)?) -> UIAlertController {
        let alert = UIAlertController(title: String(localized: "Download Failed"), message: message, preferredStyle: .alert)
        if let retry {
            alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { _ in retry() })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Copy"), style: .default) { _ in
            UIPasteboard.general.string = message
        })
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        return alert
    }

    static func confirmation(title: String, action: String, cancel: String = String(localized: "Cancel"),
                             confirm: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in confirm() })
        alert.addAction(UIAlertAction(title: cancel, style: .cancel))
        return alert
    }
}

extension DownloadsPageController {
    var acceptsActions: Bool { !retired && identity == .current }

    var canPresentDownloadAction: Bool {
        acceptsActions && viewIfLoaded?.window != nil && !isBeingDismissed && presentedViewController == nil
            && libraryNavigationOwner?.presentedViewController == nil
    }

    func show(_ alert: UIAlertController, source: CGRect? = nil) {
        guard canPresentDownloadAction else { return }
        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = source ?? CGRect(x: view.bounds.midX, y: view.safeAreaInsets.top, width: 1, height: 1)
        }
        downloadAlert = alert
        present(alert, animated: true)
    }

    func confirm(_ request: DownloadsDeletion, source: CGRect? = nil) {
        guard !request.files.isEmpty else { return }
        show(DownloadsAlerts.confirmation(title: request.title, action: request.action) { [weak self] in
            guard let self, acceptsActions else { return }
            onDelete?(request)
        }, source: source)
    }

    func showFailure(_ message: String, task: DownloadManager.ActiveDownload) {
        let manager = DownloadManager.shared
        let retry = { [weak self] in
            guard self?.acceptsActions == true, manager.active.contains(task) else { return }
            manager.retry(id: task.id)
        }
        let canRetry = task.phase == .failed(message) && manager.active.contains(task)
        show(DownloadsAlerts.failure(message, retry: canRetry ? retry : nil))
    }

    func showUnavailable(_ file: DownloadFileSnapshot, source: CGRect? = nil) {
        let alert = DownloadsAlerts.unavailable { [weak self] redownload in
            guard let self, acceptsActions, !file.filesExist else { return }
            requestMutation(file, redownload: redownload, source: source)
        }
        show(alert)
    }

    // Both the missing-file alert and delete confirmation can lead to the export-lock sheet.
    func afterDownloadAlert(_ action: @escaping () -> Void) {
        guard let alert = downloadAlert, let presenter = alert.presentingViewController,
              presenter.presentedViewController === alert else { return action() }
        if let transition = alert.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { context in
               if !context.isCancelled { action() }
           }) { return }
        presenter.dismiss(animated: true, completion: action)
    }
}
