import UIKit

extension CommentReplyNavigationController {
    func mount(in parent: UIViewController, container: UIView, below sibling: UIView? = nil) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addChild(self)
        if let sibling {
            container.insertSubview(view, belowSubview: sibling)
        } else {
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        didMove(toParent: parent)
    }

    func evictFromDrawer() {
        retire()
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
    }
}

enum CommentPresentationPop {
    case zoom
    case pan

    // Zoom reports the current location; pan recognizers supply the original touch location.
    func startsAtLeadingEdge(x: CGFloat, width: CGFloat, isRTL: Bool,
                             velocityX: CGFloat, velocityY: CGFloat) -> Bool {
        guard width > 0 else { return false }
        let threshold: CGFloat = self == .zoom ? 36 : 40
        let atEdge = isRTL ? x >= width - threshold : x <= threshold
        return atEdge && (isRTL ? -velocityX : velocityX) > abs(velocityY)
    }

    static func shouldFinish(state: UIGestureRecognizer.State, progress: CGFloat, velocity: CGFloat) -> Bool {
        guard state == .ended else { return false }
        return progress >= 0.4 ? velocity > -500 : progress >= 0.08 && velocity >= 500
    }
}
