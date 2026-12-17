import Observation
import UIKit

@MainActor
enum LoginForm {
    static func label(_ style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textColor = color
        return label
    }

    static func field(_ placeholder: String, type: UITextContentType) -> UITextField {
        let field = UITextField()
        field.placeholder = placeholder
        field.textContentType = type
        field.isSecureTextEntry = type == .password
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        let height = field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        // A hidden arranged field (the SMS code) must be able to collapse to zero.
        height.priority = .init(999)
        height.isActive = true
        return field
    }

    static func column(in view: UIView) -> UILayoutGuide {
        let column = UILayoutGuide()
        view.addLayoutGuide(column)
        let safe = view.safeAreaLayoutGuide
        let fill = column.widthAnchor.constraint(equalTo: safe.widthAnchor)
        fill.priority = .init(999)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: ReadableWidth.form), fill,
            column.topAnchor.constraint(equalTo: view.topAnchor),
            column.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        return column
    }

    static func group(_ rows: UIView...) -> UIStackView {
        let group = UIStackView()
        group.axis = .vertical
        group.backgroundColor = .secondarySystemGroupedBackground
        group.layer.cornerRadius = AppRadius.card
        group.layer.cornerCurve = .continuous
        group.isLayoutMarginsRelativeArrangement = true
        group.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: 16)
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let separator = UIView()
                separator.backgroundColor = .separator
                separator.heightAnchor.constraint(equalToConstant: AppStroke.hairlineWidth).isActive = true
                group.addArrangedSubview(separator)
            }
            group.addArrangedSubview(row)
        }
        return group
    }

    static func installStack(in view: UIView) -> UIStackView {
        let scroll = LoginFormScrollView()
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let column = Self.column(in: view)
        let frame = scroll.frameLayoutGuide
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: column.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: column.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -32),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        return stack
    }
}

private final class LoginFormScrollView: UIScrollView {
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize, bounds.height > 0, bounds.width > 0 else { return }
        lastSize = bounds.size
        // A keyboard or fold transition can shrink an already focused form.
        guard let field = firstResponder(in: self) else { return }
        let target: CGRect
        if let editor = field as? UITextView, let selection = editor.selectedTextRange {
            target = editor.caretRect(for: selection.end)
        } else {
            target = field.bounds
        }
        scrollRectToVisible(field.convert(target, to: self).insetBy(dx: 0, dy: -8), animated: false)
    }

    private func firstResponder(in container: UIView) -> UIView? {
        if container.isFirstResponder { return container }
        for child in container.subviews {
            if let field = firstResponder(in: child) { return field }
        }
        return nil
    }
}

class LoginPanelController: UIViewController, UIAdaptivePresentationControllerDelegate {
    var onLogin: (() -> Void)?
    private(set) var active = false
    private(set) var sheet: UINavigationController?
    private var onCancel: (() -> Void)?
    private var tornDown = false
    lazy var stack = LoginForm.installStack(in: view)

    override func viewDidLoad() {
        super.viewDidLoad()
        buildForm()
        observe()
    }

    func buildForm() {}
    func render() {}
    func handleState() {}

    private func observe() {
        guard !tornDown else { return }
        withObservationTracking {
            view.tintColor = .biliAccent
            render()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if active { handleState() }
    }

    func activate() {
        guard !tornDown, !active else { return }
        active = true
        render()
        handleState()
    }

    func deactivate() {
        active = false
    }

    func tearDown() {
        guard !tornDown else { return }
        tornDown = true
        deactivate()
        onLogin = nil
        onCancel = nil
        sheet?.presentationController?.delegate = nil
        (sheet?.topViewController as? GeetestView)?.invalidate()
        if let sheet, let presenter = sheet.presentingViewController,
           presenter.presentedViewController === sheet, !sheet.isBeingDismissed {
            presenter.dismiss(animated: false)
        }
        sheet = nil
    }

    @discardableResult
    func showSheet(_ content: UIViewController, onCancel: @escaping () -> Void = {}) -> Bool {
        guard active, sheet == nil, viewIfLoaded?.window != nil,
              (parent as? LoginPageController)?.leaving != true,
              presentedViewController == nil, navigationController?.isBeingDismissed != true else { return false }
        view.endEditing(true)
        let navigation = UINavigationController(rootViewController: content)
        navigation.view.tintColor = .biliAccent
        content.navigationItem.largeTitleDisplayMode = .never
        content.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self, weak navigation] _ in
                guard let self, let navigation, self.sheet === navigation else { return }
                self.closeSheet(completion: self.onCancel)
            }
        )
        self.onCancel = onCancel
        sheet = navigation
        navigation.presentationController?.delegate = self
        present(navigation, animated: true)
        return true
    }

    func closeSheet(completion: (() -> Void)? = nil) {
        guard active, let sheet, !sheet.isBeingDismissed,
              let presenter = sheet.presentingViewController, presenter.presentedViewController === sheet else { return }
        (sheet.topViewController as? GeetestView)?.invalidate()
        onCancel = nil
        // Dismiss from the presenter even if the region search controller is active.
        presenter.dismiss(animated: true) { [weak self, weak sheet] in
            guard let self, let sheet, self.sheet === sheet else { return }
            self.sheet = nil
            if self.active { completion?() }
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === sheet else { return }
        (sheet?.topViewController as? GeetestView)?.invalidate()
        sheet = nil
        let cancel = onCancel
        onCancel = nil
        if active { cancel?() }
    }
}

@MainActor
protocol CaptchaLoginModel: AnyObject {
    var needsCaptcha: Bool { get set }
    var captchaGT: String { get }
    var captchaChallenge: String { get }
    var captchaToken: String { get }
    var isLoading: Bool { get }
    var errorMessage: String? { get set }
    var loginSuccess: Bool { get }
    func requestCaptcha() async
    func verified(_ validation: CaptchaValidation) async
}

class CaptchaLoginController<Model: CaptchaLoginModel>: LoginPanelController {
    let model: Model
    let submit = UIButton(configuration: .plain())
    let error = LoginForm.label(.caption1, color: .systemRed)
    private var task: Task<Void, Never>?

    init(model: Model) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func buildForm() {
        submit.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        submit.addAction(UIAction { [weak self] _ in self?.submitForm() }, for: .touchUpInside)
        stack.addArrangedSubview(LoginForm.group(submit))
        stack.addArrangedSubview(error)
    }

    func updateButton(title: String, enabled: Bool) {
        // Observe both outcomes even while validation or a running task disables the button.
        let needsCaptcha = model.needsCaptcha
        let succeeded = model.loginSuccess
        let busy = model.isLoading || task != nil
        submit.isEnabled = enabled && !busy && !needsCaptcha && !succeeded
        submit.configuration?.title = busy ? nil : title
        submit.configuration?.showsActivityIndicator = busy
        error.text = model.errorMessage
        error.isHidden = error.text == nil
    }

    override func handleState() {
        if model.loginSuccess {
            onLogin?()
        } else if model.needsCaptcha, sheet == nil {
            let verify = GeetestView(gt: model.captchaGT, challenge: model.captchaChallenge, token: model.captchaToken) {
                [weak self] validation in
                self?.closeSheet { [weak self] in
                    guard let self, self.model.needsCaptcha else { return }
                    self.model.needsCaptcha = false
                    if let validation {
                        self.run { await $0.verified(validation) }
                    } else {
                        self.model.errorMessage = String(localized: "Captcha verification failed")
                    }
                }
            }
            showSheet(verify) { [weak model] in model?.needsCaptcha = false }
        }
    }

    func submitForm() {
        guard submit.isEnabled else { return }
        run { await $0.requestCaptcha() }
    }

    final func run(_ operation: @escaping @MainActor @Sendable (Model) async -> Void) {
        guard active, task == nil, !model.isLoading, !model.loginSuccess else { return }
        view.endEditing(true)
        task = Task { [weak self, model] in
            guard !Task.isCancelled else { return }
            await operation(model)
            guard !Task.isCancelled else { return }
            self?.task = nil
            self?.render()
        }
        render()
    }

    override func deactivate() {
        super.deactivate()
        task?.cancel()
        task = nil
    }
}
