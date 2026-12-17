import Observation
import SwiftUI
import UIKit

@MainActor
protocol CommentZoomDismissalHost: AnyObject {
    func dismissThenPerform(_ action: @escaping @MainActor () -> Void)
    func cancelPendingAction()
}

@MainActor
@Observable
final class CommentZoomPresentation {
    var isPresented = false
    @ObservationIgnored let anchors = CommentZoomAnchors()
    @ObservationIgnored private weak var dismissalHost: (any CommentZoomDismissalHost)?

    func dismissThenPerform(_ action: @escaping @MainActor () -> Void) {
        isPresented = false
        if let dismissalHost {
            dismissalHost.dismissThenPerform(action)
        } else {
            action()
        }
    }

    func cancelPendingAction() { dismissalHost?.cancelPendingAction() }

    func attach(_ host: any CommentZoomDismissalHost) {
        dismissalHost = host
    }

    func detach(_ host: any CommentZoomDismissalHost) {
        if dismissalHost === host { dismissalHost = nil }
    }
}

@MainActor
final class CommentZoomAnchors {
    weak var source: UIView?
    weak var header: UIView?
    weak var closeControl: UIView?
    weak var backControl: UIView?
    weak var sortControl: UIView?
    var sourceProvider: (@MainActor () -> UIView?)?
    var crossDissolvesWithoutSource = false

    var transitionSource: UIView? {
        if let sourceProvider { return sourceProvider() }
        return source
    }

    func isDismissalOrigin(globalPoint: CGPoint) -> Bool {
        guard let header, let window = header.window else { return false }
        return isDismissalOrigin(globalPoint, in: window)
    }

    func isDismissalOrigin(_ point: CGPoint, in view: UIView) -> Bool {
        guard let header, header.window === view.window,
              header.convert(header.bounds, to: view).contains(point) else { return false }
        if let closeControl, closeControl.window === view.window,
           closeControl.convert(closeControl.bounds, to: view).contains(point) { return false }
        if let backControl, backControl.window === view.window,
           backControl.convert(backControl.bounds, to: view).contains(point) { return false }
        if let sortControl, sortControl.window === view.window,
           sortControl.convert(sortControl.bounds.insetBy(dx: -4, dy: -4), to: view).contains(point) { return false }
        return true
    }
}

struct CommentZoomContainer: View {
    @State private var hasMountedHost = false
    @AppMotion private var motion
    @Environment(\.colorScheme) private var colorScheme

    let presentation: CommentZoomPresentation
    let destination: () -> CommentReplyContent
    let onPresentationChanged: (Bool) -> Void
    let allowsInteractiveDismissal: Bool
    let onDismissed: () -> Void

    init(
        presentation: CommentZoomPresentation,
        destination: @escaping () -> CommentReplyContent,
        onPresentationChanged: @escaping (Bool) -> Void,
        allowsInteractiveDismissal: Bool = true,
        onDismissed: @escaping () -> Void = {}
    ) {
        self.presentation = presentation
        self.destination = destination
        self.onPresentationChanged = onPresentationChanged
        self.allowsInteractiveDismissal = allowsInteractiveDismissal
        self.onDismissed = onDismissed
    }

    var body: some View {
        let isPresented = presentation.isPresented
        Group {
            if hasMountedHost || isPresented {
                CommentReplyZoomContainer(
                    content: isPresented ? destination() : nil,
                    mount: .drawer(.init(
                        presentation: presentation, isPresented: isPresented,
                        allowsInteractiveDismissal: allowsInteractiveDismissal,
                        reducesMotion: motion.reducesGeometry, interfaceStyle: colorScheme == .dark ? .dark : .light,
                        onPresentationChanged: onPresentationChanged, onDismissed: onDismissed
                    ))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: .bottom)
                .ignoresSafeArea(.keyboard, edges: .bottom)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: isPresented, initial: true) { _, presented in
            if presented && !hasMountedHost {
                hasMountedHost = true
            }
        }
    }
}

@MainActor
final class CommentZoomTouchOrigin: UIGestureRecognizer {
    private weak var anchors: CommentZoomAnchors?
    private weak var initialEvent: UIEvent?
    private weak var initialTouch: UITouch?
    private var beganInHeader = false

    var permitsDismissal: Bool {
        guard beganInHeader, let initialEvent, let initialTouch, let view,
              initialTouch.window === view.window,
              let touches = initialEvent.allTouches else { return false }
        let active = touches.filter { $0.phase == .began || $0.phase == .moved || $0.phase == .stationary }
        return active.count == 1 && active.first === initialTouch
    }

    init(anchors: CommentZoomAnchors) {
        self.anchors = anchors
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        initialEvent = event
        initialTouch = touches.first
        beganInHeader = if let touch = touches.first, let view, touches.count == 1 {
            anchors?.isDismissalOrigin(touch.location(in: view), in: view) == true
        } else { false }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}
