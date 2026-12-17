import UIKit

@MainActor
struct DownloadExportFilePicker {
    let fileURL: URL
    let completion: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(fileURL: fileURL, completion: completion) }

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        private let fileURL: URL
        private var completion: ((URL?) -> Void)?
        private weak var picker: UIDocumentPickerViewController?
        private var scoped = false

        init(fileURL: URL, completion: @escaping (URL?) -> Void) {
            self.fileURL = fileURL
            self.completion = completion
        }

        func present(from host: UIViewController) {
            guard completion != nil, picker == nil else { return }
            guard host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return finish(nil) }
            // Staged files normally live in our sandbox. Balance any provider grant for the entire copy.
            scoped = fileURL.startAccessingSecurityScopedResource()
            let controller = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
            picker = controller
            controller.delegate = self
            controller.presentationController?.delegate = self
            host.present(controller, animated: true)
            if controller.presentingViewController == nil { finish(nil) }
        }

        func cancel() {
            let controller = picker
            finish(nil)
            if let controller, controller.presentingViewController != nil, !controller.isBeingDismissed {
                controller.dismiss(animated: false)
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            if presentationController.presentedViewController === picker { finish(nil) }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

        private func finish(_ destination: URL?) {
            guard let completion else { return }
            self.completion = nil
            picker?.delegate = nil
            picker?.presentationController?.delegate = nil
            picker = nil
            if scoped { fileURL.stopAccessingSecurityScopedResource() }
            completion(destination)
        }
    }
}
