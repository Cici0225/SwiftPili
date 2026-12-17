import UIKit
import os

final class AppOrientation: Sendable {
    static let shared = AppOrientation()

    private let state = OSAllocatedUnfairLock<UInt>(
        initialState: UIInterfaceOrientationMask.portrait.rawValue
    )

    var mask: UIInterfaceOrientationMask {
        UIInterfaceOrientationMask(rawValue: state.withLock { $0 })
    }

    @MainActor
    func set(_ mask: UIInterfaceOrientationMask) {
        state.withLock { $0 = mask.rawValue }
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        AppKeyboardCommandController.installMenus(in: builder)
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        DeviceCapability.supportsOrientationLock ? AppOrientation.shared.mask : .all
    }
}
