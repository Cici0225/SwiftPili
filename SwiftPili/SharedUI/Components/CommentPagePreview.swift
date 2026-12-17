import UIKit

@MainActor
final class CommentPagePreview {
    private var owner = UUID()
    private weak var overlay: ImagePreviewOverlayCoordinator?

    func show(_ item: ImagePreviewItem, from page: UIViewController) {
        guard let window = page.viewIfLoaded?.window, let scene = window.windowScene else { return }
        let next = ImagePreviewOverlayCoordinator.shared(for: scene)
        if overlay !== next { dismiss() }
        overlay = next
        next.present(item: item, ownerID: owner, sourceWindow: window, clearBinding: { _ in })
    }

    func dismiss() {
        overlay?.dismiss(ownerID: owner, animated: false)
        overlay = nil
        owner = UUID()
    }
}
