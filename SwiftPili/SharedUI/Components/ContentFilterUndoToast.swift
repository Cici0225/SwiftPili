import Observation
import UIKit

// MARK: - 4-Second Undo Capsule Toast State Center

@MainActor
@Observable
final class ContentFilterUndoToastCenter {
    struct ToastItem: Identifiable, Equatable, Sendable {
        let id: UUID
        let message: String
        let undoLabel: String
        let systemImage: String

        init(
            id: UUID = UUID(),
            message: String,
            undoLabel: String = String(localized: "Undo"),
            systemImage: String = "eye.slash"
        ) {
            self.id = id
            // Never allow middle-dot separators in toast copy.
            self.message = message.replacingOccurrences(of: "\u{00B7}", with: " ")
            self.undoLabel = undoLabel.replacingOccurrences(of: "\u{00B7}", with: " ")
            self.systemImage = systemImage
        }
    }

    static let shared = ContentFilterUndoToastCenter()
    static let defaultDuration: Duration = .seconds(4)

    private(set) var currentToast: ToastItem?
    private(set) var activeHostID: UUID?

    @ObservationIgnored private var undoHandler: (@MainActor () -> Void)?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var hosts: [WeakUndoToastHost] = []

    init() {}

    @discardableResult
    func show(
        message: String,
        undoLabel: String = String(localized: "Undo"),
        systemImage: String = "eye.slash",
        duration: Duration = ContentFilterUndoToastCenter.defaultDuration,
        onUndo: @escaping @MainActor () -> Void
    ) -> ToastItem {
        dismissTask?.cancel()
        let item = ToastItem(
            message: message,
            undoLabel: undoLabel,
            systemImage: systemImage
        )
        currentToast = item
        undoHandler = onUndo
        refreshHosts()

        let toastID = item.id
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, self.currentToast?.id == toastID else { return }
            self.clearCurrent()
        }
        return item
    }

    func performUndo() {
        guard currentToast != nil else { return }
        let handler = undoHandler
        clearCurrent()
        handler?()
    }

    func dismiss(id: UUID? = nil) {
        guard let current = currentToast else { return }
        if let id, current.id != id { return }
        clearCurrent()
    }

    private func clearCurrent() {
        dismissTask?.cancel()
        dismissTask = nil
        undoHandler = nil
        currentToast = nil
        refreshHosts()
    }

    fileprivate func registerHost(_ host: ContentFilterUndoToastHost) {
        hosts.removeAll { $0.view == nil || $0.view === host }
        hosts.append(WeakUndoToastHost(host))
        if currentToast != nil { refreshHosts() }
    }

    fileprivate func unregisterHost(_ host: ContentFilterUndoToastHost) {
        hosts.removeAll { $0.view == nil || $0.view === host }
        if activeHostID == host.id { refreshHosts() }
    }

    private func refreshHosts() {
        let active = currentToast == nil ? nil : resolveActiveHostID()
        if activeHostID != active { activeHostID = active }
        for host in hosts {
            host.view?.display(host.id == active ? currentToast : nil, animated: currentToast == nil || host.id == active)
        }
    }

    private func resolveActiveHostID() -> UUID? {
        hosts.removeAll { $0.view == nil }
        let reversed = hosts.reversed()
        if let match = reversed.first(where: { $0.isEligible && $0.isOnTopController && $0.isKeyWindow }) {
            return match.id
        }
        if let match = reversed.first(where: { $0.isEligible && $0.isOnTopController && $0.isForegroundActive }) {
            return match.id
        }
        if let match = reversed.first(where: { $0.isEligible && $0.isOnTopController }) {
            return match.id
        }
        if let match = reversed.first(where: { $0.isEligible && $0.isKeyWindow }) {
            return match.id
        }
        if let match = reversed.first(where: { $0.isEligible }) {
            return match.id
        }
        return hosts.last?.id
    }
}

// MARK: - UIKit host selection

@MainActor
private final class WeakUndoToastHost {
    let id: UUID
    weak var view: ContentFilterUndoToastHost?

    init(_ host: ContentFilterUndoToastHost) {
        id = host.id
        view = host
    }

    var isEligible: Bool {
        guard let view, let window = view.window else { return false }
        guard !window.isHidden, window.alpha > 0.01 else { return false }
        var current: UIView? = view
        while let node = current {
            if node.isHidden || node.alpha <= 0.01 { return false }
            current = node.superview
        }
        return true
    }

    var isKeyWindow: Bool {
        view?.window?.isKeyWindow == true
    }

    var isForegroundActive: Bool {
        view?.window?.windowScene?.activationState == .foregroundActive
    }

    var isOnTopController: Bool {
        var responder: UIResponder? = view?.next
        while let current = responder {
            if let controller = current as? UIViewController {
                return controller.presentedViewController == nil
            }
            responder = current.next
        }
        return false
    }
}

// MARK: - Native overlay

@MainActor
final class ContentFilterUndoToastHost: UIView {
    let id = UUID()
    private let centerStore: ContentFilterUndoToastCenter
    private var capsule: ContentFilterUndoCapsule?
    private var bottomPadding: CGFloat = 16
    private var reduceTransparency = false
    private var reduceMotion = false
    private var retired = false

    init(center: ContentFilterUndoToastCenter) {
        centerStore = center
        super.init(frame: .zero)
        isAccessibilityElement = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) {
            (host: ContentFilterUndoToastHost, _) in
            host.updateStyle()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !retired else { return }
        if window != nil {
            centerStore.registerHost(self)
        } else {
            detach()
        }
    }

    func dismantle() {
        guard !retired else { return }
        retired = true
        detach()
    }

    private func detach() {
        centerStore.unregisterHost(self)
        display(nil, animated: false)
        // Dismissing capsules are no longer tracked by capsule.
        for view in subviews where view is ContentFilterUndoCapsule {
            view.removeFromSuperview()
        }
    }

    func configure(bottomPadding: CGFloat, reduceTransparency: Bool, reduceMotion: Bool) {
        self.bottomPadding = bottomPadding
        self.reduceTransparency = reduceTransparency
        self.reduceMotion = reduceMotion
        updateStyle()
    }

    private func updateStyle() {
        capsule?.applyStyle(reduced: reduceTransparency)
        setNeedsLayout()
    }

    fileprivate func display(_ item: ContentFilterUndoToastCenter.ToastItem?, animated: Bool) {
        guard capsule?.item.id != item?.id else { return }
        if let old = capsule {
            capsule = nil
            old.isUserInteractionEnabled = false
            old.accessibilityElementsHidden = true
            if animated && item == nil {
                transition(old, showing: false)
            } else {
                old.removeFromSuperview()
            }
        }
        guard let item, !retired else { return }
        let next = ContentFilterUndoCapsule(item: item)
        next.onUndo = { [weak self] in
            guard let self, self.isCurrent(item.id) else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            self.centerStore.performUndo()
        }
        next.onDismiss = { [weak self] in
            guard let self, self.isCurrent(item.id) else { return }
            self.centerStore.dismiss(id: item.id)
        }
        capsule = next
        addSubview(next)
        updateStyle()
        layoutIfNeeded()
        if animated { transition(next, showing: true) }
    }

    private func isCurrent(_ itemID: UUID) -> Bool {
        capsule?.item.id == itemID && centerStore.activeHostID == id && centerStore.currentToast?.id == itemID
    }

    private func transition(_ view: UIView, showing: Bool) {
        let offset = CGAffineTransform(translationX: 0, y: reduceMotion ? 0 : view.bounds.height + bottomPadding)
        if showing {
            view.alpha = 0
            view.transform = offset
        }
        UIView.animate(withDuration: reduceMotion ? 0.18 : 0.28, delay: 0, usingSpringWithDamping: 0.9,
                       initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            view.alpha = showing ? 1 : 0
            view.transform = showing ? .identity : offset
        } completion: { _ in
            if !showing { view.removeFromSuperview() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let capsule else { return }
        let width = min(420, max(0, bounds.width - 2 * AppSpacing.l))
        guard width > 0 else { capsule.isHidden = true; return }
        capsule.isHidden = false
        let height = ceil(capsule.systemLayoutSizeFitting(
            CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height)
        capsule.bounds.size = CGSize(width: width, height: height)
        capsule.center = CGPoint(x: bounds.midX, y: bounds.maxY - bottomPadding - height / 2)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

@MainActor
final class ContentFilterUndoCapsule: UIView {
    let item: ContentFilterUndoToastCenter.ToastItem
    var onUndo: (() -> Void)?
    var onDismiss: (() -> Void)?
    private let surface = UIVisualEffectView()
    private let icon = UIImageView()
    private let message = UILabel()
    private let undo = UIButton(type: .system)
    private let row = UIStackView()
    private var cornerRadius: CGFloat {
        let radius = min(bounds.width, bounds.height) / 2
        return traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? min(24, radius) : radius
    }

    init(item: ContentFilterUndoToastCenter.ToastItem) {
        self.item = item
        super.init(frame: .zero)
        surface.isUserInteractionEnabled = false
        surface.clipsToBounds = true
        addSubview(surface)
        icon.image = UIImage(systemName: item.systemImage)
        icon.tintColor = .secondaryLabel
        icon.isAccessibilityElement = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        message.text = item.message
        message.adjustsFontForContentSizeCategory = true
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        undo.isAccessibilityElement = true
        undo.accessibilityTraits.insert(.button)
        undo.accessibilityLabel = item.undoLabel
        undo.addAction(UIAction { [weak self] _ in self?.onUndo?() }, for: .primaryActionTriggered)
        undo.setContentHuggingPriority(.required, for: .horizontal)
        undo.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        row.spacing = 12
        row.alignment = .center
        row.addArrangedSubview(icon)
        row.addArrangedSubview(message)
        row.addArrangedSubview(undo)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
        accessibilityElements = [message, undo]
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned(_:))))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func applyStyle(reduced: Bool) {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.axis = large ? .vertical : .horizontal
        icon.isHidden = large
        row.setCustomSpacing(large ? 8 : 28, after: message)
        message.numberOfLines = large ? 0 : 2
        message.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 15, weight: .medium), compatibleWith: traitCollection
        )
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
            .applying(UIImage.SymbolConfiguration(weight: .semibold))
        var config = UIButton.Configuration.filled()
        config.title = item.undoLabel
        config.cornerStyle = .capsule
        config.baseForegroundColor = .biliAccent
        config.baseBackgroundColor = UIColor.biliAccent.withAlphaComponent(0.14)
        config.contentInsets = .init(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.titleLineBreakMode = .byWordWrapping
        config.titleTextAttributesTransformer = .init { input in
            var output = input
            output.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
            return output
        }
        undo.configuration = config
        if #available(iOS 26.0, *) {
            surface.cornerConfiguration = large ? .corners(radius: .fixed(24)) : .capsule()
        }
        if !reduced, #available(iOS 26.0, *) {
            if !(surface.effect is UIGlassEffect) {
                let glass = UIGlassEffect(style: .regular)
                glass.isInteractive = true
                surface.effect = glass
            }
            surface.backgroundColor = .clear
            surface.layer.borderWidth = 0
            layer.shadowOpacity = 0
        } else {
            if reduced { surface.effect = nil }
            else if surface.effect == nil { surface.effect = UIBlurEffect(style: .regular) }
            surface.backgroundColor = reduced ? .secondarySystemBackground : .clear
            surface.layer.borderColor = UIColor.label.withAlphaComponent(0.10).resolvedColor(with: traitCollection).cgColor
            surface.layer.borderWidth = 0.5
            layer.shadowOpacity = 0.16
            layer.shadowRadius = 12
            layer.shadowOffset = CGSize(width: 0, height: 4)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        surface.frame = bounds
        if #unavailable(iOS 26.0) { surface.layer.cornerRadius = cornerRadius }
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).contains(point)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isUserInteractionEnabled, let onDismiss else { return false }
        onDismiss()
        return true
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .ended { endDrag(translation: gesture.translation(in: self)) }
    }

    func endDrag(translation: CGPoint) {
        if translation.y > 18 { onDismiss?() }
    }
}

// MARK: - Shared Video Card Context Menu Builder (UIKit Home & Search Cards)

struct VideoCardContextMenuTarget: Sendable {
    let aid: Int?
    let bvid: String?
    let title: String
    let ownerMid: Int?
    let ownerName: String
    let ownerFace: String?
}

@MainActor
enum VideoCardContextMenuBuilder {
    static func configuration(for target: VideoCardContextMenuTarget) -> UIContextMenuConfiguration? {
        let hasVideoID = (target.aid.map { $0 > 0 } ?? false)
            || (LocalContentFilterStore.normalizedBVID(target.bvid) != nil)
        let hasOwnerMID = (target.ownerMid ?? 0) > 0
        guard hasVideoID || hasOwnerMID else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            var actions: [UIAction] = []

            if AuthManager.shared.isLoggedIn, hasVideoID {
                let dislikeAction = UIAction(
                    title: String(localized: "Not Interested"),
                    image: UIImage(systemName: "hand.thumbsdown")
                ) { _ in
                    Self.performCloudDislike(target)
                }
                actions.append(dislikeAction)
            }

            if hasVideoID {
                let hideVideoAction = UIAction(
                    title: String(localized: "Locally Hide This Video"),
                    image: UIImage(systemName: "eye.slash")
                ) { _ in
                    Self.performLocalHideVideo(target)
                }
                actions.append(hideVideoAction)
            }

            if let mid = target.ownerMid, mid > 0 {
                let displayName = target.ownerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "UID \(mid)"
                    : target.ownerName
                let blockUPAction = UIAction(
                    title: String(format: String(localized: "Locally Block UP: %@"), displayName),
                    image: UIImage(systemName: "person.slash"),
                    attributes: .destructive
                ) { _ in
                    Self.performLocalBlockUP(mid: mid, name: displayName, face: target.ownerFace)
                }
                actions.append(blockUPAction)
            }

            return UIMenu(title: "", children: actions)
        }
    }

    static func performCloudDislike(_ target: VideoCardContextMenuTarget) {
        let store = LocalContentFilterStore.shared
        store.markSessionDisliked(aid: target.aid, bvid: target.bvid)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let aid = target.aid
        let bvid = target.bvid
        Task {
            do {
                try await VideoAPI.dislikeArchive(aid: aid, bvid: bvid, dislike: true)
            } catch {
                if !BiliAPIRetryPolicy.isCancellation(error) {
                    PlayerLog.log("[ContentFilter] cloud dislike failed: \(error)")
                }
            }
        }

        ContentFilterUndoToastCenter.shared.show(
            message: String(localized: "Marked as not interested"),
            systemImage: "hand.thumbsdown"
        ) {
            store.unmarkSessionDisliked(aid: aid, bvid: bvid)
            Task {
                _ = try? await VideoAPI.dislikeArchive(aid: aid, bvid: bvid, dislike: false)
            }
        }
    }

    static func performLocalHideVideo(_ target: VideoCardContextMenuTarget) {
        let store = LocalContentFilterStore.shared
        let added = store.blockVideo(
            aid: target.aid,
            bvid: target.bvid,
            title: target.title,
            ownerName: target.ownerName
        )
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let aid = target.aid
        let bvid = target.bvid
        ContentFilterUndoToastCenter.shared.show(
            message: String(localized: "Hidden video locally"),
            systemImage: "eye.slash"
        ) {
            if let added {
                store.unblockVideo(id: added.id)
            } else {
                store.unblockVideo(aid: aid, bvid: bvid)
            }
        }
    }

    static func performLocalBlockUP(mid: Int, name: String, face: String?) {
        let store = LocalContentFilterStore.shared
        _ = store.blockUP(mid: mid, name: name, face: face)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        ContentFilterUndoToastCenter.shared.show(
            message: String(format: String(localized: "Locally blocked UP \"%@\""), name),
            systemImage: "person.slash"
        ) {
            store.unblockUP(mid: mid)
        }
    }
}
