import Observation
import UIKit

final class PlayerStageAirPlayView: UIView {
    private var picker: SystemAirPlayPickerView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func bind() {
        guard picker == nil else { return }
        // Each binding owns a fresh presenter ID; the picker tracks window changes.
        let view = SystemAirPlayPickerView(frame: bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picker = view
        addSubview(view)
    }

    func detach() {
        guard let picker else { return }
        self.picker = nil
        picker.detach()
        picker.removeFromSuperview()
    }
}

@MainActor @Observable
final class CastPickerSession {
    private(set) var request: UUID?
    @ObservationIgnored private weak var host: CastPickerHost?
    @ObservationIgnored private var activeID: UUID?

    func setPresented(_ presented: Bool) {
        if presented {
            if request == nil { request = UUID() }
        } else {
            request = nil
        }
    }

    func claim(_ next: CastPickerHost, request id: UUID) -> Bool {
        guard request == id else { return false }
        if host !== next {
            let previous = host
            host = next
            previous?.relinquish()
        }
        activeID = id
        return true
    }

    func release(_ previous: CastPickerHost, request id: UUID, userDismissed: Bool) {
        guard host === previous, activeID == id else { return }
        host = nil
        activeID = nil
        if userDismissed, request == id { request = nil }
    }
}

final class CastPickerHost: UIViewController {
    private let session: CastPickerSession
    private let source: any CastDeviceSource
    private let sheet = PageNavigationSheet()
    private var requested: UUID?
    private var displayed: UUID?
    private var isOwner: () -> Bool = { false }
    private var retry: Task<Void, Never>?
    private var readRequest: (() -> UUID?)?
    private var observation = 0
    private var presentation = 0

    init(session: CastPickerSession, source: any CastDeviceSource) {
        self.session = session
        self.source = source
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func makeSharedSourceHost() -> CastPickerHost {
        let source = PlayerCastingController.shared
        return CastPickerHost(session: source.pickerSession, source: source)
    }

    override func loadView() {
        let anchor = UIView(frame: .zero)
        anchor.isUserInteractionEnabled = false
        anchor.accessibilityElementsHidden = true
        view = anchor
    }

    func mount(in parent: UIViewController, request: @escaping () -> UUID?, isOwner: @escaping () -> Bool) {
        if self.parent !== parent {
            if self.parent != nil { unmount() }
            parent.addChild(self)
            parent.view.addSubview(view)
            didMove(toParent: parent)
        }
        bind(request: request, isOwner: isOwner)
    }

    func unmount() {
        detach()
        guard parent != nil else { return }
        willMove(toParent: nil)
        viewIfLoaded?.removeFromSuperview()
        removeFromParent()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        observeRequest()
        reconcile()
    }

    func bind(request: @escaping () -> UUID?, isOwner: @escaping () -> Bool) {
        readRequest = request
        self.isOwner = isOwner
        observeRequest()
    }

    private func observeRequest() {
        guard let readRequest else { return }
        observation &+= 1
        let token = observation
        let next = withObservationTracking {
            let id = session.request
            return isOwner() && readRequest() == id ? id : nil
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observation == token else { return }
                self.observeRequest()
            }
        }
        update(request: next, isOwner: isOwner)
    }

    func detach() {
        observation &+= 1
        readRequest = nil
        isOwner = { false }
        relinquish()
    }

    func update(request: UUID?, isOwner: @escaping () -> Bool) {
        self.isOwner = isOwner
        if requested != request { relinquish() }
        requested = request
        guard request != nil else { return }
        // Let the player finish mounting and any outgoing sheet begin dismissal.
        schedule()
    }

    private func schedule(after delay: Duration = .zero) {
        guard retry == nil, displayed == nil else { return }
        retry = Task { @MainActor [weak self] in
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            self.retry = nil
            self.reconcile()
        }
    }

    private func reconcile() {
        guard let id = requested, session.request == id, displayed == nil,
              isOwner(), readRequest == nil || readRequest?() == id,
              viewIfLoaded?.window != nil else { return }
        var ancestor: UIViewController? = self
        while let controller = ancestor {
            if controller.presentedViewController != nil || controller.isBeingDismissed {
                schedule(after: .milliseconds(200))
                return
            }
            ancestor = controller.parent
        }
        // Claiming stops the previous window's discovery. Wait until this presenter is free.
        guard session.claim(self, request: id) else { return }
        let picker = CastDevicePickerController(source: source)
        picker.onClose = { [weak self, weak picker] in
            guard let self, let picker, self.sheet.root === picker else { return }
            self.sheet.dismiss()
        }
        displayed = id
        presentation &+= 1
        let token = presentation
        let accepted = sheet.present(picker, from: self, detents: [.medium(), .large()]) { [weak self, weak picker] in
            picker?.detach()
            guard let self, self.presentation == token, self.displayed == id else { return }
            self.displayed = nil
            self.session.release(self, request: id, userDismissed: self.isOwner())
        }
        if !accepted {
            displayed = nil
            session.release(self, request: id, userDismissed: false)
            schedule(after: .milliseconds(200))
        }
    }

    func relinquish() {
        presentation &+= 1
        retry?.cancel()
        retry = nil
        let old = requested
        requested = nil
        displayed = nil
        if let old { session.release(self, request: old, userDismissed: false) }
        sheet.dismiss(animated: false)
    }
}
