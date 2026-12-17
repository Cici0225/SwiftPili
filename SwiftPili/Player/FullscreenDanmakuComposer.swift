import UIKit

struct DanmakuComposerSendGate: Equatable, Sendable {
    private(set) var isSending = false

    mutating func begin(draft: String) -> String? {
        guard !isSending else { return nil }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        isSending = true
        return text
    }

    mutating func settle() {
        isSending = false
    }
}

struct DanmakuNotice: Equatable, Sendable {
    let text: String
    let id = UUID()
}

final class DanmakuNoticeHost: UIView {
    private var current: DanmakuNotice?
    private var pill: FullscreenDanmakuNoticeView?
    private var expiry: Task<Void, Never>?
    private var onExpire: ((DanmakuNotice) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ notice: DanmakuNotice?, onExpire: @escaping (DanmakuNotice) -> Void) {
        guard let notice else { reset(); return }
        self.onExpire = onExpire
        guard current != notice else { return }
        current = notice
        let view = pill ?? FullscreenDanmakuNoticeView(text: notice.text)
        if pill == nil {
            pill = view
            addSubview(view)
        }
        view.text = notice.text
        setNeedsLayout()
        scheduleExpiry()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let pill else { return }
        let width = max(0, bounds.width - 2 * AppSpacing.l)
        pill.bounds.size = pill.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        pill.center = CGPoint(x: bounds.midX, y: bounds.midY + FullscreenDanmakuNoticeView.verticalOffset)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard window != nil, let current else { return }
        expiry = Task { [weak self] in
            try? await Task.sleep(for: FullscreenDanmakuNoticeView.duration)
            guard !Task.isCancelled else { return }
            self?.expire(current)
        }
    }

    func expire(_ notice: DanmakuNotice) {
        guard current == notice else { return }
        let callback = onExpire
        reset()
        callback?(notice)
    }

    func reset() {
        expiry?.cancel()
        expiry = nil
        current = nil
        onExpire = nil
        pill?.removeFromSuperview()
        pill = nil
    }
}
