import AVKit
import UIKit

final class SystemAirPlayPickerView: UIView, AVRoutePickerViewDelegate {
    private let picker = AVRoutePickerView()
    private let presenterID = UUID()
    private var detached = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        picker.prioritizesVideoDevices = true
        picker.activeTintColor = .biliAccent
        picker.delegate = self
        picker.alpha = 0.01
        picker.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        addSubview(picker)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !detached else { return }
        let casting = PlayerCastingController.shared
        if window == nil {
            casting.unregisterSystemAirPlayPickerPresenter(id: presenterID)
        } else {
            casting.registerSystemAirPlayPickerPresenter(id: presenterID) { [weak self] in
                guard let self, self.window != nil, !self.detached else { return }
                self.routeButton(in: self.picker)?.sendActions(for: .touchUpInside)
            }
        }
    }

    func detach() {
        detached = true
        picker.delegate = nil
        PlayerCastingController.shared.unregisterSystemAirPlayPickerPresenter(id: presenterID)
    }

    private func routeButton(in view: UIView) -> UIButton? {
        for child in view.subviews {
            if let button = child as? UIButton ?? routeButton(in: child) { return button }
        }
        return nil
    }

    nonisolated func routePickerViewWillBeginPresentingRoutes(_: AVRoutePickerView) {
        Task { @MainActor in PlayerCastingController.shared.noteSystemAirPlayPickerWillPresent() }
    }

    nonisolated func routePickerViewDidEndPresentingRoutes(_: AVRoutePickerView) {
        Task { @MainActor in PlayerCastingController.shared.noteSystemAirPlayPickerDidDismiss() }
    }
}
