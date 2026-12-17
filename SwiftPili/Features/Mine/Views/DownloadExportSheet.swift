import UIKit

@MainActor
final class DownloadExportSheet {
    private let sheet = PageNavigationSheet()
    private(set) var file: DownloadFileSnapshot?

    func present(_ source: DownloadExportSource, file: DownloadFileSnapshot, from host: UIViewController) {
        guard self.file == nil else { return }
        let page = DownloadExportPageController(source: source) { [weak self] in self?.sheet.dismiss() }
        if sheet.present(page, from: host, form: DeviceCapability.supportsPadFormSheetPresentation,
                         detents: [.medium()], cleanup: { [weak self, weak page] in
            page?.tearDown()
            self?.file = nil
        }) {
            self.file = file
        } else {
            page.tearDown()
        }
    }

    func dismiss() { sheet.dismiss(animated: false) }
}
