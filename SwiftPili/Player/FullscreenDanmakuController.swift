import Observation
import UIKit

/// A host may disappear while a send is pending. Only the draft that started it may settle it.
@MainActor
final class FullscreenDanmakuController {
    typealias Draft = PlayerViewModel.FullscreenDanmakuDraftReceipt

    struct State {
        let currentHost: Bool
        let fullscreen: Bool
        let requested: Bool
        let online: Bool
        let generation: Int
        let session: UUID
        let failure: PlayerViewModel.FullscreenDanmakuFailure?
    }

    @MainActor
    struct Client {
        let state: () -> State
        let open: () -> (receipt: Draft, text: String)?
        let isCurrent: (Draft) -> Bool
        let retain: (String, Draft) -> Bool
        let discard: (Draft) -> Void
        let handOff: (String, Draft) -> Void
        let takeFailure: () -> String?
        let close: () -> Void
        let send: (String) async -> String?

        func admits(_ receipt: Draft, generation: Int) -> Bool {
            let current = state()
            return current.generation == generation && current.session == receipt.accountSession
                && current.online && isCurrent(receipt)
        }

        static func live(receipt: PlayerPresentationReceipt, hostID: UUID) -> Self {
            let player = PlayerViewModel.shared
            return Self(state: {
                State(currentHost: player.isCurrentPresentationReceipt(receipt, hostIdentity: hostID),
                      fullscreen: player.isFullscreen, requested: player.fullscreenDanmakuComposerPresented,
                      online: player.mode.usesOnlineVODServices, generation: player.loadGeneration,
                      session: AuthManager.shared.sessionGeneration, failure: player.fullscreenVODDanmakuSendFailure)
            }, open: {
                guard let current = player.fullscreenPresentationReceipt, current == receipt else { return nil }
                return player.openFullscreenDanmakuDraft(presentation: current, hostIdentity: hostID)
            }, isCurrent: { player.isCurrentFullscreenDanmakuDraft($0) },
            retain: { player.retainFullscreenDanmakuDraft($0, receipt: $1) },
            discard: { player.discardFullscreenDanmakuDraft(receipt: $0) },
            handOff: { player.handOffFullscreenDanmakuFailure($0, receipt: $1) },
            takeFailure: { player.takeFullscreenDanmakuFailure(ownerLease: receipt.context.ownerLease) },
            close: { player.fullscreenDanmakuComposerPresented = false },
            send: { await player.sendDanmaku(text: $0) })
        }
    }

    private let client: Client
    private weak var stage: UIView?
    private var observationID = 0
    private var draft: Draft?
    private var text = ""
    private var generation = 0
    private(set) var sending: Draft?
    private(set) var input: FullscreenDanmakuInputView?
    private(set) var notice: FullscreenDanmakuNoticeView?
    private var hideTask: Task<Void, Never>?

    init(client: Client) { self.client = client }

    func attach(to stage: UIView) {
        guard self.stage !== stage else { return }
        if self.stage != nil { detach() }
        self.stage = stage
        observe()
    }

    func detach() {
        observationID &+= 1
        unmount(keepingDraft: true, animated: false)
        hideNotice()
        stage = nil
    }

    private func observe() {
        guard let stage else { return }
        observationID &+= 1
        let id = observationID
        let state = withObservationTracking {
            client.state()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observationID == id else { return }
                self.observe()
            }
        }
        guard state.currentHost, state.fullscreen, state.online else {
            unmount(keepingDraft: true, animated: false)
            hideNotice()
            return
        }
        if let draft, !isValid(draft, state: state) {
            unmount(keepingDraft: false, animated: false)
            hideNotice()
            if state.requested { client.close() }
            return
        }
        if state.failure != nil, let message = client.takeFailure() { showNotice(message) }
        guard state.requested else {
            unmount(keepingDraft: true, animated: true)
            return
        }
        guard input == nil else { return }
        guard let opened = client.open() else { client.close(); return }
        draft = opened.receipt
        generation = state.generation
        text = opened.text
        let field = FullscreenDanmakuInputView(frame: stage.bounds)
        input = field
        field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        configure(field, receipt: opened.receipt)
        stage.addSubview(field)
        animate(field, visible: true)
    }

    private func isValid(_ receipt: Draft, state: State) -> Bool {
        state.session == receipt.accountSession && generation == state.generation && client.isCurrent(receipt)
    }

    private func configure(_ field: FullscreenDanmakuInputView, receipt: Draft) {
        field.configure(draft: text, isSending: sending == receipt, onEdit: { [weak self] text in
            guard self?.draft == receipt else { return }
            self?.text = text
        }, onSubmit: { [weak self] in self?.submit(receipt) },
        onClose: { [weak self] in self?.close(receipt, keep: false) },
        onDismissKeepingDraft: { [weak self] in self?.close(receipt, keep: true) },
        onFocusLost: { [weak self] in self?.close(receipt, keep: true) })
    }

    private func close(_ receipt: Draft, keep: Bool) {
        guard draft == receipt else { return }
        let state = client.state()
        let retain = keep && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !retain { client.discard(receipt) }
        unmount(keepingDraft: retain, animated: true)
        hideNotice()
        if state.currentHost && state.requested { client.close() }
    }

    private func unmount(keepingDraft: Bool, animated: Bool) {
        guard let field = input, let draft else { return }
        if keepingDraft, sending != draft, isValid(draft, state: client.state()) {
            _ = client.retain(text, draft)
        }
        self.draft = nil
        text = ""
        input = nil
        field.tearDown()
        field.isUserInteractionEnabled = false
        if animated { animate(field, visible: false) } else { field.removeFromSuperview() }
    }

    private func submit(_ receipt: Draft) {
        let state = client.state()
        guard let input, draft == receipt, sending != receipt, state.requested, state.online,
              state.currentHost, state.fullscreen, isValid(receipt, state: state) else { return }
        let submitted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitted.isEmpty else { close(receipt, keep: false); return }
        sending = receipt
        configure(input, receipt: receipt)
        let submittedGeneration = generation
        // Keep the transaction, not the presenting view controller, alive across dismissal.
        Task { [client, weak self] in
            defer { if self?.sending == receipt { self?.sending = nil } }
            guard client.admits(receipt, generation: submittedGeneration) else { return }
            let error = await client.send(submitted)
            guard client.admits(receipt, generation: submittedGeneration) else { return }
            if error == nil { client.discard(receipt) }
            else if !client.retain(submitted, receipt) { return }
            let latest = client.state()
            guard let self, self.draft == receipt, latest.currentHost, latest.fullscreen, latest.requested else {
                if let error { client.handOff(error, receipt) }
                return
            }
            self.unmount(keepingDraft: false, animated: true)
            client.close()
            self.showNotice(error ?? String(localized: "Danmaku sent"))
        }
    }

    private func animate(_ field: UIView, visible: Bool) {
        let offset = UIAccessibility.isReduceMotionEnabled ? 0 : field.bounds.height
        if visible { field.alpha = 0; field.transform = CGAffineTransform(translationX: 0, y: offset) }
        UIView.animate(withDuration: KeyboardAnimation.currentDuration, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            field.alpha = visible ? 1 : 0
            field.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: offset)
        } completion: { _ in if !visible { field.removeFromSuperview() } }
    }

    private func showNotice(_ message: String) {
        guard let stage else { return }
        hideNotice()
        let view = FullscreenDanmakuNoticeView(text: message)
        notice = view
        view.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: stage.centerYAnchor, constant: FullscreenDanmakuNoticeView.verticalOffset),
            view.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -2 * AppSpacing.l),
        ])
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: FullscreenDanmakuNoticeView.duration)
            guard !Task.isCancelled else { return }
            self?.hideNotice()
        }
    }

    private func hideNotice() {
        hideTask?.cancel()
        hideTask = nil
        notice?.removeFromSuperview()
        notice = nil
    }
}

final class FullscreenDanmakuNoticeView: UIVisualEffectView {
    static let duration: Duration = .seconds(3)
    static let verticalOffset: CGFloat = -76
    private let label = PlayerHUDCapsule.label(.subheadline, weight: .medium)

    var text: String {
        get { label.text ?? "" }
        set { label.text = newValue }
    }

    init(text: String) {
        super.init(effect: nil)
        overrideUserInterfaceStyle = .dark
        isUserInteractionEnabled = false
        clipsToBounds = true
        if UIAccessibility.isReduceTransparencyEnabled {
            backgroundColor = .secondarySystemGroupedBackground
        } else if #available(iOS 26, *) {
            effect = UIGlassEffect(style: .regular)
        } else { effect = UIBlurEffect(style: .regular) }
        label.textAlignment = .center
        label.numberOfLines = 2
        label.text = text
        contentView.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        // Measure against the pill itself, not the effect's separately sized content view.
        let x = IPadKeyboardComposerLayout.pillHorizontalPadding
        let y = IPadKeyboardComposerLayout.pillVerticalPadding
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -x),
            label.topAnchor.constraint(equalTo: topAnchor, constant: y),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -y),
        ])
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let padding = 2 * IPadKeyboardComposerLayout.pillHorizontalPadding
        let width = max(1, size.width - padding)
        let fit = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(size.width, ceil(fit.width) + padding),
                      height: ceil(fit.height) + 2 * IPadKeyboardComposerLayout.pillVerticalPadding)
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority,
                                          verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        let limit = horizontal == .required ? targetSize.width : CGFloat.greatestFiniteMagnitude
        var result = sizeThatFits(CGSize(width: limit, height: .greatestFiniteMagnitude))
        if horizontal == .required { result.width = targetSize.width }
        if vertical == .required { result.height = targetSize.height }
        return result
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
