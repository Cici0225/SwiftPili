import UIKit

@MainActor
final class PlayerStageTouchView: UIView {
    private let surface = PlayerSurfaceGestureView(frame: .zero)
    private var reserve: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        addSubview(surface)
        registerForTraitChanges([UITraitLayoutDirection.self]) { (view: PlayerStageTouchView, _) in
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { nil }

    func bind(leadingReserve: CGFloat, usesPagingDrag: Bool, enabled: Bool,
              send: @escaping (PlayerSurfaceGestureView.Event) -> Void) {
        guard enabled else { detach(); return }
        reserve = leadingReserve.isFinite ? max(0, leadingReserve) : 0
        isUserInteractionEnabled = true
        setNeedsLayout()
        surface.configure(leadingReserve: reserve, usesPagingDrag: usesPagingDrag, send: send)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = min(reserve, bounds.width)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        surface.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
        surface.frame = CGRect(x: bounds.minX + (rtl ? 0 : inset), y: bounds.minY,
                               width: bounds.width - inset, height: bounds.height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    func detach() {
        isUserInteractionEnabled = false
        surface.detach()
    }
}

@MainActor
final class PlayerSurfaceGestureView: UIView, UIGestureRecognizerDelegate {
    enum Event {
        case began(CGPoint)
        case moved(CGSize)
        case ended(CGPoint, CGSize)
        case cancelled
        case pinch(CGFloat)
        case pinchEnded
    }

    private let contact = PlayerSurfaceContactRecognizer(target: nil, action: nil)
    private let pinch = UIPinchGestureRecognizer(target: nil, action: nil)
    private var send: ((Event) -> Void)?
    private var contactSink: ((Event) -> Void)?
    private var pinchSink: ((Event) -> Void)?
    private var leadingReserve: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        contact.addTarget(self, action: #selector(contactChanged))
        pinch.addTarget(self, action: #selector(pinchChanged))
        for recognizer in [contact as UIGestureRecognizer, pinch] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesEnded = false
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) { nil }

    func configure(leadingReserve: CGFloat, usesPagingDrag: Bool, send: @escaping (Event) -> Void) {
        self.leadingReserve = leadingReserve
        self.send = send
        isUserInteractionEnabled = true
        pinch.isEnabled = true
        let cancelled = usesPagingDrag ? contactSink : nil
        if usesPagingDrag { contactSink = nil }
        if contact.isEnabled == usesPagingDrag { contact.isEnabled = !usesPagingDrag }
        cancelled?(.cancelled)
    }

    func detach() {
        let oldContact = contactSink
        let oldPinch = pinchSink
        contactSink = nil
        pinchSink = nil
        send = nil
        isUserInteractionEnabled = false
        contact.isEnabled = false
        pinch.isEnabled = false
        oldContact?(.cancelled)
        oldPinch?(.pinchEnded)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private var surfaceLocation: CGPoint {
        let local = convert(contact.position, from: nil)
        let inset = effectiveUserInterfaceLayoutDirection == .rightToLeft ? 0 : leadingReserve
        return CGPoint(x: local.x + inset, y: local.y)
    }

    @objc private func contactChanged() {
        switch contact.state {
        case .began: receive(.began(surfaceLocation))
        case .changed: receive(.moved(contact.translation))
        case .ended: receive(.ended(surfaceLocation, contact.translation))
        case .cancelled, .failed: receive(.cancelled)
        default: break
        }
    }

    @objc private func pinchChanged() {
        switch pinch.state {
        case .began: receive(.pinch(pinch.scale), beginsPinch: true)
        case .changed: receive(.pinch(pinch.scale))
        case .ended, .cancelled, .failed: receive(.pinchEnded)
        default: break
        }
    }

    // SwiftUI can replace send mid-gesture. Retire each sink before invoking
    // its terminal callback, which may synchronously dismantle the view.
    func receive(_ event: Event, beginsPinch: Bool = false) {
        let sink: ((Event) -> Void)?
        switch event {
        case .began:
            guard contact.isEnabled, contactSink == nil else { return }
            contactSink = send
            sink = contactSink
        case .moved:
            sink = contactSink
        case .ended, .cancelled:
            sink = contactSink
            contactSink = nil
        case .pinch:
            if beginsPinch { pinchSink = send }
            sink = pinchSink
        case .pinchEnded:
            sink = pinchSink
            pinchSink = nil
        }
        sink?(event)
    }
}

// Keep a short history in window coordinates: the page itself moves under the finger.
struct PlayerPagingMotion {
    private var samples: [(time: TimeInterval, y: CGFloat)] = []

    mutating func record(_ y: CGFloat, at time: TimeInterval) {
        guard y.isFinite, time.isFinite else { return }
        if let last = samples.last, last.time >= time { samples.removeLast() }
        samples.removeAll { time - $0.time > 0.1 }
        samples.append((time, y))
    }

    func projected(_ distance: CGFloat) -> CGFloat {
        guard let first = samples.first, let last = samples.last,
              last.time - first.time >= 0.008 else { return distance }
        let velocity = (last.y - first.y) / (last.time - first.time)
        let rate = UIScrollView.DecelerationRate.normal.rawValue
        let predicted = distance + velocity * rate / (1 - rate) / 1000
        return predicted.isFinite ? predicted : distance
    }
}

@MainActor
final class PlayerStagePagingInput: NSObject, UIGestureRecognizerDelegate {
    enum Event {
        case began(CGPoint, overlay: Bool)
        case moved(CGSize, overlay: Bool)
        case ended(CGPoint, CGSize, predicted: CGFloat, overlay: Bool)
        case cancelled
    }

    struct Binding {
        let id: ObjectIdentifier
        let lease: PlayerSurfaceLease
        let generation: Int
        let overlay: Bool
        let reserve: CGFloat
        let send: (Event) -> Void
    }

    private let contact = PlayerSurfaceContactRecognizer(target: nil, action: nil)
    private let coordinates = PlayerStagePagingCoordinates()
    private var binding: Binding?
    private var active: Binding?

    override init() {
        super.init()
        contact.delegate = self
        contact.addTarget(self, action: #selector(changed))
        contact.delaysTouchesBegan = false
        contact.delaysTouchesEnded = false
    }

    func bind(_ next: Binding?, to view: UIView) {
        if next == nil && binding == nil { return }
        if binding?.id != next?.id || binding?.lease != next?.lease || binding?.generation != next?.generation ||
            binding?.overlay != next?.overlay ||
            binding?.reserve != next?.reserve || contact.view !== view {
            detach()
        }
        guard let next else { return }
        binding = next
        coordinates.view = view
        contact.minimumDistance = next.overlay ? 12 : 0
        contact.cancelsTouchesInView = false
        if contact.view !== view { view.addGestureRecognizer(contact) }
    }

    func detach() {
        let outgoing = active
        active = nil
        binding = nil
        coordinates.cancel()
        coordinates.view = nil
        contact.view?.removeGestureRecognizer(contact)
        outgoing?.send(.cancelled)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !(other is UIScreenEdgePanGestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let binding, let view = contact.view else { return false }
        guard Self.accepts(touch.view, in: view) else { return false }
        let point = touch.location(in: view)
        let distance = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? view.bounds.maxX - point.x : point.x - view.bounds.minX
        return distance >= binding.reserve
    }

    static func accepts(_ hit: UIView?, in view: UIView) -> Bool {
        var target = hit
        while let child = target, child !== view {
            if child is UITextView || child is UIControl { return false }
            target = child.superview
        }
        return target === view
    }

    @objc private func changed() {
        switch contact.state {
        case .began:
            guard let binding, let start = coordinates.begin(contact.origin, reserve: binding.reserve) else { return }
            active = binding
            binding.send(.began(start, overlay: binding.overlay))
            if binding.overlay, let active { active.send(.moved(contact.translation, overlay: true)) }
        case .changed:
            if let active { active.send(.moved(contact.translation, overlay: active.overlay)) }
        case .ended:
            guard let outgoing = active else { return }
            active = nil
            let delta = contact.translation
            guard let end = coordinates.finish(start: contact.origin, translation: delta) else {
                outgoing.send(.cancelled)
                return
            }
            outgoing.send(.ended(end, delta, predicted: contact.motion.projected(delta.height), overlay: outgoing.overlay))
        case .cancelled, .failed:
            let outgoing = active
            active = nil
            coordinates.cancel()
            outgoing?.send(.cancelled)
        default: break
        }
    }
}

// Track the original finger from touch-down. A second finger must not shift the
// translation to the pinch centroid, or restart the hold timer when it lifts.
private final class PlayerSurfaceContactRecognizer: UIGestureRecognizer {
    private var primary: UITouch?
    var minimumDistance: CGFloat = 0
    private(set) var origin = CGPoint.zero
    private(set) var motion = PlayerPagingMotion()
    private(set) var position = CGPoint.zero
    var translation: CGSize {
        CGSize(width: position.x - origin.x, height: position.y - origin.y)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard primary == nil, let touch = touches.first else { return }
        primary = touch
        origin = touch.location(in: nil)
        position = origin
        motion.record(position.y, at: touch.timestamp)
        if minimumDistance == 0 { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let primary, touches.contains(primary) else { return }
        position = primary.location(in: nil)
        motion.record(position.y, at: primary.timestamp)
        if state == .possible {
            guard hypot(translation.width, translation.height) >= minimumDistance else { return }
            state = .began
        } else {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let primary, touches.contains(primary) else { return }
        position = primary.location(in: nil)
        motion.record(position.y, at: primary.timestamp)
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let primary, touches.contains(primary) else { return }
        state = .cancelled
    }

    override func reset() {
        super.reset()
        primary = nil
        motion = PlayerPagingMotion()
    }
}
