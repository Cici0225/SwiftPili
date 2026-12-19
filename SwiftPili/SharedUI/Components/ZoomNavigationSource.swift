import SwiftUI
import UIKit

@MainActor
protocol ZoomCoverCellProviding: AnyObject {
    var zoomCoverView: UIView { get }
}

@MainActor
protocol ZoomTransitionSourceProviding: AnyObject {
    /// Returns the visible media cover/thumbnail view corresponding to the zoom token,
    /// or `nil` if offscreen, hidden, or recycled.
    func zoomTransitionSourceView(for token: UUID) -> UIView?
}

extension MinePageController: ZoomTransitionSourceProviding {
    func zoomTransitionSourceView(for token: UUID) -> UIView? {
        historyZoomSource(id: token)
    }
}

extension DownloadsPageController: ZoomTransitionSourceProviding {
    func zoomTransitionSourceView(for token: UUID) -> UIView? {
        nativeZoomSource(for: token)
    }
}

@MainActor
final class ZoomSourceRegistry<ItemKey: Hashable> {
    private var token: UUID?
    private var key: ItemKey?

    func register(key: ItemKey) -> UUID {
        let id = UUID()
        self.token = id
        self.key = key
        return id
    }

    func resolve(token: UUID, lookup: (ItemKey) -> UIView?) -> UIView? {
        guard self.token == token, let key,
              let view = lookup(key),
              view.window != nil, !view.isHidden, view.alpha > 0.01, !view.bounds.isEmpty
        else { return nil }
        return view
    }

    func reset() {
        token = nil
        key = nil
    }
}

extension UIViewController {
    @MainActor
    func resolveZoomTransitionSource(for token: UUID) -> UIView? {
        if let provider = self as? ZoomTransitionSourceProviding,
           let view = provider.zoomTransitionSourceView(for: token) {
            return view
        }
        for child in children.reversed() {
            if let view = child.resolveZoomTransitionSource(for: token) {
                return view
            }
        }
        return nil
    }
}

enum DetailTransitionStyle: String, CaseIterable {
    case edgeSwipe
    case zoom

    static let storageKey = "detail_transition_style"

    static var current: Self {
        get { Self(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .edgeSwipe }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    var label: String {
        switch self {
        case .edgeSwipe: String(localized: "Edge Swipe")
        case .zoom: String(localized: "Zoom (Experimental)")
        }
    }

    func allowsZoom(_ motion: AppMotionPreferences) -> Bool {
        self == .zoom && !motion.reducesGeometry
    }
}

enum PlayerZoomTransition {
    @MainActor
    static func make(
        for displayedController: UIViewController,
        sourceViewProvider: @escaping @MainActor () -> UIView?
    ) -> UIViewController.Transition {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak displayedController] context in
            guard let view = displayedController?.viewIfLoaded else { return false }
            let width = view.bounds.width
            let isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let x = context.location.x
            let edgeThreshold: CGFloat = 44
            let startsAtLeadingEdge = isRTL ? (width > 0 && x >= width - edgeThreshold) : (x <= edgeThreshold)
            guard startsAtLeadingEdge else { return false }
            let dx = context.velocity.dx
            let dy = context.velocity.dy
            let forwardHorizontal = isRTL ? dx < 0 : dx > 0
            return forwardHorizontal && abs(dx) >= abs(dy)
        }
        return .zoom(options: options) { _ in
            sourceViewProvider()
        }
    }
}

struct RouteZoomSource: Hashable, Sendable {
    let id: UUID?

    static let none = RouteZoomSource(id: nil)

    static func == (lhs: Self, rhs: Self) -> Bool { true }
    func hash(into hasher: inout Hasher) {}
}

private struct NavigationZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

private struct ZoomSourceAnchorBinding: Sendable {
    let id: UUID
    let reportsPreference: Bool
}

private struct ZoomSourceAnchorKey: EnvironmentKey {
    static let defaultValue: ZoomSourceAnchorBinding? = nil
}

private struct ZoomDestinationSuppressedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ZoomSourceAnchoredKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension EnvironmentValues {
    var navigationZoomNamespace: Namespace.ID? {
        get { self[NavigationZoomNamespaceKey.self] }
        set { self[NavigationZoomNamespaceKey.self] = newValue }
    }

    fileprivate var zoomSourceAnchor: ZoomSourceAnchorBinding? {
        get { self[ZoomSourceAnchorKey.self] }
        set { self[ZoomSourceAnchorKey.self] = newValue }
    }

    var zoomDestinationSuppressed: Bool {
        get { self[ZoomDestinationSuppressedKey.self] }
        set { self[ZoomDestinationSuppressedKey.self] = newValue }
    }
}

enum ZoomSourceBindingMode: Sendable {
    case automatic
    case outerContainer
    case childAnchor
}

struct ZoomSourceButton<Label: View>: View {
    var id: AnyHashable?
    var isEnabled = true
    var cornerRadius: CGFloat?
    var anchorMode: ZoomSourceBindingMode = .automatic
    var isCurrent: () -> Bool = { true }
    let open: (RouteZoomSource) -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        ZoomSourceButtonBody(
            isEnabled: isEnabled, cornerRadius: cornerRadius,
            anchorMode: anchorMode, isCurrent: isCurrent,
            open: open, label: label
        )
        .id(id)
    }
}

private struct ZoomSourceButtonBody<Label: View>: View {
    let isEnabled: Bool
    let cornerRadius: CGFloat?
    let anchorMode: ZoomSourceBindingMode
    let isCurrent: () -> Bool
    let open: (RouteZoomSource) -> Void
    @ViewBuilder var label: () -> Label
    @State private var sourceID = UUID()
    @State private var isAnchored = false
    @Environment(\.navigationZoomNamespace) private var namespace
    @AppMotion private var motion

    private struct StandDown: Hashable {
        let id: UUID
    }

    var body: some View {
        let button = Button {
            guard isCurrent() else { return }
            let usesZoom = namespace != nil && DetailTransitionStyle.current.allowsZoom(motion)
            open(usesZoom ? RouteZoomSource(id: sourceID) : .none)
        } label: {
            switch anchorMode {
            case .automatic:
                label()
                    .environment(
                        \.zoomSourceAnchor,
                        ZoomSourceAnchorBinding(id: sourceID, reportsPreference: true)
                    )
            case .outerContainer:
                label()
                    .environment(\.zoomSourceAnchor, nil)
            case .childAnchor:
                label()
                    .environment(
                        \.zoomSourceAnchor,
                        ZoomSourceAnchorBinding(id: sourceID, reportsPreference: false)
                    )
            }
        }
        .buttonStyle(.plain)

        Group {
            switch anchorMode {
            case .automatic:
                button
                    .onPreferenceChange(ZoomSourceAnchoredKey.self) { isAnchored = $0 }
                    .modifier(ZoomTransitionSource(
                        id: isAnchored ? AnyHashable(StandDown(id: sourceID)) : AnyHashable(sourceID),
                        cornerRadius: isAnchored ? nil : cornerRadius
                    ))
            case .outerContainer:
                button
                    .modifier(ZoomTransitionSource(
                        id: AnyHashable(sourceID),
                        cornerRadius: cornerRadius
                    ))
            case .childAnchor:
                button
            }
        }
        .disabled(!isEnabled)
    }
}

private struct ZoomSourceAnchor: ViewModifier {
    let cornerRadius: CGFloat?
    @Environment(\.zoomSourceAnchor) private var anchor

    @ViewBuilder
    func body(content: Content) -> some View {
        if let anchor {
            let sourceContent = content
                .modifier(ZoomTransitionSource(
                    id: AnyHashable(anchor.id), cornerRadius: cornerRadius
                ))
                .environment(\.zoomSourceAnchor, nil)
            if anchor.reportsPreference {
                sourceContent
                    .preference(key: ZoomSourceAnchoredKey.self, value: true)
            } else {
                sourceContent
            }
        } else {
            content
        }
    }
}

private struct ZoomTransitionSource: ViewModifier {
    let id: AnyHashable
    let cornerRadius: CGFloat?
    @Environment(\.navigationZoomNamespace) private var namespace
    @AppMotion private var motion

    @ViewBuilder
    func body(content: Content) -> some View {
        if let namespace, DetailTransitionStyle.current.allowsZoom(motion) {
            if let cornerRadius {
                content.matchedTransitionSource(id: id, in: namespace) { source in
                    source
                        .background(.clear)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            } else {
                content.matchedTransitionSource(id: id, in: namespace) { source in
                    source
                        .background(.clear)
                }
            }
        } else {
            content
        }
    }
}

private struct ZoomDestination: ViewModifier {
    let sourceID: UUID?
    @Environment(\.navigationZoomNamespace) private var namespace
    @Environment(\.zoomDestinationSuppressed) private var suppressed
    @AppMotion private var motion

    @ViewBuilder
    func body(content: Content) -> some View {
        if let sourceID, let namespace, !suppressed, DetailTransitionStyle.current.allowsZoom(motion) {
            content.navigationTransition(
                .zoom(sourceID: AnyHashable(sourceID), in: namespace)
            )
        } else {
            content
        }
    }
}

extension View {
    func zoomSourceAnchor(cornerRadius: CGFloat? = VideoCardMetrics.cornerRadius) -> some View {
        modifier(ZoomSourceAnchor(cornerRadius: cornerRadius))
    }

    func zoomDestination(_ source: RouteZoomSource) -> some View {
        modifier(ZoomDestination(sourceID: source.id))
    }
}

extension Route {
    var zoomSourceID: UUID? {
        switch self {
        case .videoDetail(let target): target.zoomSourceID
        case .liveRoom(_, let zoom), .bangumiDetail(_, let zoom), .bangumiHistory(_, _, let zoom): zoom.id
        case .offlinePlayer(_, let zoom), .offlinePager(_, let zoom): zoom.id
        default: nil
        }
    }
}
