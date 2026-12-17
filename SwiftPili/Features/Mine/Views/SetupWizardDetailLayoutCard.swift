import UIKit

extension SetupWizardPageController {
    func detailLayoutCard() -> UIView {
        card(String(localized: "iPad Detail Layout"), icon: "rectangle.split.2x1", rows: [
            choice(String(localized: "Hero First"), selected: !settings.detailStartsInStage) { [settings] in
                settings.detailStartsInStage = false
            },
            choice(String(localized: "Direct Stage"), selected: settings.detailStartsInStage) { [settings] in
                settings.detailStartsInStage = true
            },
        ])
    }
}
