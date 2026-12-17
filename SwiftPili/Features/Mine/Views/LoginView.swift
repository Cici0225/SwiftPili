import CoreImage.CIFilterBuiltins
import UIKit

@MainActor
protocol LoginQRModel: AnyObject {
    var state: QRCodeLoginViewModel.State { get }
    func generateQRCode() async
    func cancel()
}

extension QRCodeLoginViewModel: LoginQRModel {}

final class QRLoginController: LoginPanelController {
    private let model: any LoginQRModel
    private let spinner = UIActivityIndicatorView(style: .large)
    private let symbol = UIImageView()
    private let status = LoginForm.label(.headline)
    private let detail = LoginForm.label(.body, color: .secondaryLabel)
    private let qr = UIImageView()
    private let retry = UIButton(configuration: .filled())
    private let importButton = UIButton(configuration: .tinted())
    private var generation: Task<Void, Never>?
    private var confirmation: Task<Void, Never>?

    init(model: any LoginQRModel = QRCodeLoginViewModel()) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func buildForm() {
        stack.alignment = .center
        stack.spacing = 24
        symbol.preferredSymbolConfiguration = .init(textStyle: .largeTitle)
        status.textAlignment = .center
        detail.textAlignment = .center
        qr.layer.magnificationFilter = .nearest
        qr.layer.minificationFilter = .nearest
        qr.backgroundColor = .white
        qr.contentMode = .scaleAspectFit
        qr.layer.cornerRadius = 16
        qr.layer.cornerCurve = .continuous
        qr.clipsToBounds = true
        qr.isAccessibilityElement = true
        qr.accessibilityLabel = String(localized: "QR Code")
        retry.addTarget(self, action: #selector(generate), for: .touchUpInside)
        importButton.configuration?.title = String(localized: "Import Cookies")
        importButton.addTarget(self, action: #selector(importCookies), for: .touchUpInside)
        let separator = UIView()
        separator.backgroundColor = .separator
        let top = UIView(), bottom = UIView()
        for item in [top, spinner, symbol, status, qr, detail, retry, bottom, separator, importButton] {
            stack.addArrangedSubview(item)
        }
        let preferredHeight = stack.heightAnchor.constraint(equalTo: view.safeAreaLayoutGuide.heightAnchor, constant: -32)
        preferredHeight.priority = .defaultLow
        let size = qr.heightAnchor.constraint(equalToConstant: 228)
        size.priority = .init(999)
        NSLayoutConstraint.activate([
            size, preferredHeight, qr.widthAnchor.constraint(equalTo: qr.heightAnchor),
            qr.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            top.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            top.heightAnchor.constraint(equalTo: bottom.heightAnchor),
            separator.heightAnchor.constraint(equalToConstant: AppStroke.hairlineWidth),
            separator.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48),
        ])
    }

    override func activate() {
        guard !active else { return }
        super.activate()
        if active, sheet == nil, model.state == .idle { generate() }
    }

    override func deactivate() {
        guard active else { return }
        super.deactivate()
        confirmation?.cancel()
        confirmation = nil
        stopGenerating()
    }

    private func stopGenerating() {
        generation?.cancel()
        generation = nil
        model.cancel()
        qr.image = nil
    }

    @objc private func generate() {
        guard active, sheet == nil else { return }
        generation?.cancel()
        generation = Task { [model] in
            guard !Task.isCancelled else { return }
            await model.generateQRCode()
        }
    }

    override func handleState() {
        guard model.state == .confirmed, confirmation == nil else { return }
        confirmation = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, self.active, self.model.state == .confirmed else { return }
            self.onLogin?()
        }
    }

    override func render() {
        spinner.stopAnimating()
        symbol.image = nil
        symbol.tintColor = .systemGreen
        detail.text = nil
        qr.image = nil
        retry.isHidden = true
        importButton.isEnabled = model.state != .confirmed
        switch model.state {
        case .idle, .loading:
            spinner.startAnimating()
            status.text = String(localized: "Generating QR Code...")
        case .ready(let url, _):
            status.text = String(localized: "Scan with BiliBili app")
            qr.image = Self.qrImage(url)
        case .scanning:
            symbol.image = UIImage(systemName: "checkmark.circle")
            status.text = String(localized: "Scanned! Confirm on your phone.")
        case .confirmed:
            symbol.image = UIImage(systemName: "checkmark.circle.fill")
            status.text = String(localized: "Login successful!")
        case .expired:
            symbol.image = UIImage(systemName: "qrcode")
            symbol.tintColor = .secondaryLabel
            status.text = String(localized: "QR Code expired")
            retry.configuration?.title = String(localized: "Regenerate")
            retry.isHidden = false
        case .failed(let message):
            symbol.image = UIImage(systemName: "exclamationmark.triangle")
            symbol.tintColor = .systemOrange
            status.text = String(localized: "Login Failed")
            detail.text = message
            retry.configuration?.title = String(localized: "Retry")
            retry.isHidden = false
        }
        symbol.isHidden = symbol.image == nil
        qr.isHidden = qr.image == nil
        detail.isHidden = detail.text == nil
    }

    private static func qrImage(_ string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: 228, height: 228)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 228, height: 228))
            context.cgContext.interpolationQuality = .none
            UIImage(cgImage: image).draw(in: CGRect(x: 14, y: 14, width: 200, height: 200))
        }
    }

    @objc private func importCookies() {
        guard active, sheet == nil, model.state != .confirmed else { return }
        let editor = LoginCookieImport()
        editor.onImport = { [weak self, weak editor] cookies in
            guard let self, active, let editor, sheet?.viewControllers.first === editor else { return }
            closeSheet { [weak self] in
                guard let self, self.active else { return }
                AuthManager.shared.loginWithCookies(
                    sessData: cookies.sessData, biliJct: cookies.biliJct,
                    dedeUserID: cookies.dedeUserID, ckMd5: cookies.ckMd5
                )
                self.onLogin?()
            }
        }
        if showSheet(editor, onCancel: { [weak self] in self?.generate() }) {
            stopGenerating()
        }
    }
}
