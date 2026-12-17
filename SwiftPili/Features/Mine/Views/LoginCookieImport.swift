import UIKit

extension QRLoginCredentials {
    init?(cookieString raw: String) {
        var cookies: [String: String] = [:]
        for pair in raw.split(separator: ";") {
            let parts = pair.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            cookies[String(parts[0])] = String(parts[1])
        }
        self.init(values: cookies)
    }
}

final class LoginCookieImport: UIViewController, UITextViewDelegate {
    let editor = UITextView()
    let submit = UIButton(configuration: .plain())
    private let error = LoginForm.label(.caption1, color: .systemRed)
    var onImport: ((QRLoginCredentials) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Cookie Import")
        view.backgroundColor = .systemGroupedBackground
        let stack = LoginForm.installStack(in: view)
        let label = LoginForm.label(.footnote, color: .secondaryLabel)
        label.text = String(localized: "Paste your cookie string")
        stack.addArrangedSubview(label)
        editor.accessibilityLabel = label.text
        editor.font = .preferredFont(forTextStyle: .body)
        editor.adjustsFontForContentSizeCategory = true
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.spellCheckingType = .no
        editor.smartQuotesType = .no
        editor.smartDashesType = .no
        editor.backgroundColor = .secondarySystemGroupedBackground
        editor.layer.cornerRadius = AppRadius.card
        editor.layer.cornerCurve = .continuous
        editor.heightAnchor.constraint(equalToConstant: 144).isActive = true
        editor.delegate = self
        stack.addArrangedSubview(editor)
        submit.configuration?.title = String(localized: "Import")
        submit.isEnabled = false
        submit.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        submit.addTarget(self, action: #selector(importCookies), for: .touchUpInside)
        stack.addArrangedSubview(LoginForm.group(submit))
        error.text = String(localized: "Missing credentials in cookies")
        error.isHidden = true
        stack.addArrangedSubview(error)
    }

    func textViewDidChange(_ textView: UITextView) {
        submit.isEnabled = !textView.text.isEmpty
        error.isHidden = true
    }

    @objc private func importCookies() {
        guard let cookies = QRLoginCredentials(cookieString: editor.text) else {
            error.isHidden = false
            return
        }
        editor.text = nil
        submit.isEnabled = false
        onImport?(cookies)
    }
}
