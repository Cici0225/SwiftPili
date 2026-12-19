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

    @MainActor
    static func lockPolicyChanged(from previous: UITraitCollection, to current: UITraitCollection) -> Bool {
        guard current.userInterfaceIdiom == .phone, previous.userInterfaceIdiom == .phone else { return false }
        func locks(_ traits: UITraitCollection) -> Bool {
            DeviceCapability.supportsOrientationLock(
                idiom: traits.userInterfaceIdiom,
                horizontalSizeClass: traits.horizontalSizeClass,
                verticalSizeClass: traits.verticalSizeClass
            )
        }
        return locks(previous) != locks(current)
    }

    @MainActor
    static func observeDisplayChanges(in window: UIWindow) {
        window.registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
            (window: UIWindow, previous: UITraitCollection) in
            guard lockPolicyChanged(from: previous, to: window.traitCollection),
                  !PlayerFullscreenTransitionState.shared.isHostActive,
                  !PlayerViewModel.shared.isFullscreen else { return }
            // UIKit chooses the orientation supported by the new display.
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            // Exiting fullscreen on the cover explicitly requested portrait.
            // Release that scene preference after UIKit applies the expanded traits.
            guard !DeviceCapability.supportsOrientationLock(for: window) else { return }
            Task { @MainActor [weak window] in
                guard let window, let scene = window.windowScene,
                      !DeviceCapability.supportsOrientationLock(for: window),
                      !PlayerFullscreenTransitionState.shared.isHostActive,
                      !PlayerViewModel.shared.isFullscreen else { return }
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: [])) { error in
                    PlayerLog.log("[Orientation] expanded scene request rejected: \(error.localizedDescription)")
                }
            }
        }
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
        DeviceCapability.supportsOrientationLock(for: window) ? AppOrientation.shared.mask : .all
    }
}
