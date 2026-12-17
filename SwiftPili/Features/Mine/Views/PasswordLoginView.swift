import UIKit

extension PasswordLoginViewModel: CaptchaLoginModel {
    func verified(_ validation: CaptchaValidation) async {
        await login(captcha: validation)
    }
}

final class PasswordLoginView: CaptchaLoginController<PasswordLoginViewModel> {
    let username = LoginForm.field(String(localized: "Phone / Email"), type: .username)
    let password = LoginForm.field(String(localized: "Password"), type: .password)

    convenience init() { self.init(model: PasswordLoginViewModel()) }

    override func buildForm() {
        username.returnKeyType = .next
        password.returnKeyType = .go
        username.addAction(UIAction { [weak self] _ in
            self?.password.becomeFirstResponder()
        }, for: .editingDidEndOnExit)
        password.addAction(UIAction { [weak self] _ in self?.submitForm() }, for: .editingDidEndOnExit)
        for field in [username, password] {
            field.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.model.username = self.username.text ?? ""
                self.model.password = self.password.text ?? ""
                self.render()
            }, for: .editingChanged)
        }
        stack.addArrangedSubview(LoginForm.group(username, password))
        super.buildForm()
    }

    override func render() {
        username.isEnabled = !model.isLoading
        password.isEnabled = !model.isLoading
        updateButton(title: String(localized: "Login"), enabled: !model.username.isEmpty && !model.password.isEmpty)
    }

    override func tearDown() {
        super.tearDown()
        username.text = nil
        password.text = nil
        model.password = ""
    }
}
