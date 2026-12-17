import UIKit

/// The side column belongs to the comment thread, including its navigation.
@MainActor
enum DetailCompanionPanel {
    static func embed(_ replies: UIView, in panel: UIView) {
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        panel.layer.cornerRadius = DetailStageLayout.panelCornerRadius
        replies.frame = panel.bounds
        replies.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        panel.addSubview(replies)
    }

    static func style(_ panel: UIView, cinematic: Bool, reduced: Bool) {
        panel.backgroundColor = cinematic
            ? (reduced ? UIColor(white: 0.11, alpha: 1) : UIColor.white.withAlphaComponent(0.075))
            : .secondarySystemGroupedBackground
    }
}
