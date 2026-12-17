import UIKit

@MainActor
final class FullscreenDanmakuInputView: UIView, UITextFieldDelegate {
    private let backdrop = UIControl()
    private let pill = UIVisualEffectView()
    let field = UITextField()
    let closeButton = UIButton(type: .system)
    let sendButton = UIButton(type: .custom)
    private let circle = UIView()
    private let arrow = UIImageView(image: UIImage(systemName: "arrow.up", withConfiguration:
        UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var restingBottom: NSLayoutConstraint!
    private var availableWidth: NSLayoutConstraint!
    private var preferredWidth: NSLayoutConstraint!
    private var hasFocused = false
    private var isSending = false
    private var isClosing = false
    private var onEdit: ((String) -> Void)?
    private var onSubmit: (() -> Void)?
    private var onClose: (() -> Void)?
    private var onDismissKeepingDraft: (() -> Void)?
    private var onFocusLost: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        accessibilityViewIsModal = true
        backdrop.isAccessibilityElement = false
        backdrop.addTarget(self, action: #selector(dismissKeepingDraft), for: .touchUpInside)
        backdrop.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        pill.clipsToBounds = true
        pill.layer.cornerCurve = .continuous
        updateEffect()
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        closeButton.tintColor = .white.withAlphaComponent(0.85)
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        field.delegate = self
        field.returnKeyType = .send
        field.keyboardAppearance = .dark
        field.textColor = .white
        field.tintColor = .biliAccent
        field.font = .preferredFont(forTextStyle: .callout)
        field.adjustsFontForContentSizeCategory = true
        field.attributedPlaceholder = NSAttributedString(string: String(localized: "Send danmaku"),
            attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.55)])
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(self, action: #selector(edited), for: .editingChanged)
        sendButton.addTarget(self, action: #selector(submit), for: .touchUpInside)
        spinner.color = .white
        circle.isUserInteractionEnabled = false
        circle.layer.cornerRadius = UnifiedComposerMetrics.sendButtonDiameter / 2
        [backdrop, pill].forEach { addSubview($0) }
        [closeButton, field, sendButton].forEach { pill.contentView.addSubview($0) }
        sendButton.addSubview(circle)
        [arrow, spinner].forEach { circle.addSubview($0) }
        installLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(updateEffect),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardHiding),
            name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func installLayout() {
        [backdrop, pill, closeButton, field, sendButton, circle, arrow, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        keyboardLayoutGuide.usesBottomSafeArea = false
        let keyboardClearance = pill.bottomAnchor.constraint(
            lessThanOrEqualTo: keyboardLayoutGuide.topAnchor, constant: -UnifiedComposerMetrics.keyboardGap
        )
        keyboardClearance.priority = UILayoutPriority(999)
        restingBottom = pill.bottomAnchor.constraint(equalTo: bottomAnchor)
        restingBottom.priority = .defaultHigh
        availableWidth = pill.widthAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor)
        preferredWidth = pill.widthAnchor.constraint(equalTo: safeAreaLayoutGuide.widthAnchor)
        preferredWidth.priority = .defaultHigh
        let target = UnifiedComposerMetrics.hitTargetSize
        let diameter = UnifiedComposerMetrics.sendButtonDiameter
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: topAnchor), backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor), backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            preferredWidth, availableWidth, restingBottom,
            pill.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            pill.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor),
            keyboardClearance,
            pill.heightAnchor.constraint(greaterThanOrEqualToConstant: UnifiedComposerMetrics.barMinHeight),
            closeButton.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 1),
            sendButton.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -1),
            field.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor),
            field.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -AppSpacing.xs),
            field.topAnchor.constraint(equalTo: pill.contentView.topAnchor, constant: 5),
            field.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor, constant: -5),
            circle.widthAnchor.constraint(equalToConstant: diameter), circle.heightAnchor.constraint(equalToConstant: diameter),
            circle.centerXAnchor.constraint(equalTo: sendButton.centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor)
        ])
        if DeviceCapability.supportsPadKeyboardDock {
            pill.widthAnchor.constraint(lessThanOrEqualToConstant: IPadKeyboardComposerLayout.maxWidth).isActive = true
        }
        for button in [closeButton, sendButton] {
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: target), button.heightAnchor.constraint(equalToConstant: target),
                button.centerYAnchor.constraint(equalTo: pill.contentView.centerYAnchor)
            ])
        }
        for icon in [arrow, spinner] {
            icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor).isActive = true
            icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor).isActive = true
        }
    }

    override func layoutSubviews() {
        let margin: CGFloat = bounds.height >= bounds.width ? 20 : AppSpacing.l
        let offset = -min(2 * margin, max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right))
        availableWidth.constant = offset
        preferredWidth.constant = offset
        restingBottom.constant = -UnifiedComposerMetrics.resolvedRestingBottomPadding(
            ignoresContainerBottomSafeArea: true, physicalBottomSafeArea: window?.safeAreaInsets.bottom ?? safeAreaInsets.bottom,
            isKeyboardVisible: false
        )
        super.layoutSubviews()
        pill.layer.cornerRadius = pill.bounds.height / 2
    }

    @objc private func updateEffect() {
        pill.backgroundColor = nil
        if UIAccessibility.isReduceTransparencyEnabled {
            pill.effect = nil
            pill.backgroundColor = .secondarySystemGroupedBackground
        } else if #available(iOS 26, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            pill.effect = glass
        } else {
            pill.effect = UIBlurEffect(style: .regular)
        }
    }

    func configure(draft: String, isSending: Bool, onEdit: @escaping (String) -> Void,
                   onSubmit: @escaping () -> Void, onClose: @escaping () -> Void,
                   onDismissKeepingDraft: @escaping () -> Void, onFocusLost: @escaping () -> Void) {
        self.onEdit = onEdit
        self.onSubmit = onSubmit
        self.onClose = onClose
        self.onDismissKeepingDraft = onDismissKeepingDraft
        self.onFocusLost = onFocusLost
        self.isSending = isSending
        field.isEnabled = !isSending
        if field.markedTextRange == nil, field.text != draft { field.text = draft }
        updateSendButton()
        requestFocus()
    }

    func tearDown() {
        isClosing = true
        onEdit = nil
        onSubmit = nil
        onClose = nil
        onDismissKeepingDraft = nil
        onFocusLost = nil
        field.resignFirstResponder()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        requestFocus()
    }

    private func requestFocus() {
        guard window != nil, onEdit != nil, !hasFocused, !isSending, !isClosing else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, !self.hasFocused, !self.isSending, !self.isClosing else { return }
            self.field.becomeFirstResponder()
        }
    }

    private func updateSendButton() {
        let ready = !isSending && !(field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sendButton.isEnabled = ready
        sendButton.accessibilityLabel = isSending ? String(localized: "Sending…") : String(localized: "Send")
        circle.backgroundColor = isSending ? UIColor.biliAccent.withAlphaComponent(0.65)
            : (ready ? .biliAccent : .tertiarySystemFill)
        arrow.tintColor = ready ? .white : .tertiaryLabel
        arrow.isHidden = isSending
        if isSending { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(submit))]
    }

    @objc private func edited() {
        guard !isSending, !isClosing else { return }
        updateSendButton()
        onEdit?(field.text ?? "")
    }

    @objc private func submit() {
        guard !isClosing, !isSending, field.markedTextRange == nil, sendButton.isEnabled else { return }
        onSubmit?()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) { hasFocused = true }
    func textFieldDidEndEditing(_ textField: UITextField) { reportFocusLoss() }

    @objc private func keyboardHiding() {
        // Keyboard transitions during rotation or input-method changes can hide
        // the current keyboard without ending text-field editing.
        guard !field.isFirstResponder else { return }
        reportFocusLoss()
    }

    private func reportFocusLoss() {
        guard !isClosing, UnifiedComposerDismissPolicy.shouldTreatFocusLossAsDismiss(
            hasAcquiredFocusOnce: hasFocused, isSending: isSending
        ) else { return }
        isClosing = true
        onFocusLost?()
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        if pan.state == .ended { dismissKeepingDraft() }
    }

    @objc private func dismissKeepingDraft() {
        guard !isClosing, !isSending else { return }
        isClosing = true
        field.resignFirstResponder()
        onDismissKeepingDraft?()
    }

    @objc private func close() {
        guard !isClosing else { return }
        isClosing = true
        field.resignFirstResponder()
        onClose?()
    }
}
