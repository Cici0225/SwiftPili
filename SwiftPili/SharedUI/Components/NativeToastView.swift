import UIKit

@MainActor
final class NativeToastView: UIView {
    private let surface = GlassBackdropSurface()
    private let stack = ToastContentView()
    private var lastLaidOutBounds: CGRect = .zero
    private var lastShadowOpacity: Float = -1

    convenience init(effect: UIVisualEffect?) {
        self.init(frame: .zero)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = false
        addSubview(surface)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        updateSurface()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateSurface),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil
        )
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func updateSurface() {
        let reduced = UIAccessibility.isReduceTransparencyEnabled
        surface.apply(.init(
            shape: .capsule,
            interactive: false,
            reduceTransparency: reduced,
            fallbackBlur: .systemMaterial,
            reducedBackground: .secondarySystemBackground,
            fallbackBorderWidth: 0.5,
            fallbackBorderColor: UIColor.label.withAlphaComponent(0.08)
        ))
        if #available(iOS 26.0, *) {
            layer.shadowOpacity = reduced ? 0.14 : 0
        } else {
            layer.shadowOpacity = 0.14
        }
        if !bounds.isEmpty {
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let currentBounds = bounds
        let currentShadowOpacity = layer.shadowOpacity
        guard currentBounds != lastLaidOutBounds || currentShadowOpacity != lastShadowOpacity else { return }
        lastLaidOutBounds = currentBounds
        lastShadowOpacity = currentShadowOpacity
        surface.syncFrame(to: currentBounds)
        let radius = currentBounds.height / 2
        layer.shadowPath = currentShadowOpacity > 0
            ? UIBezierPath(roundedRect: currentBounds, cornerRadius: radius).cgPath : nil
    }

    func configure(_ message: ToastMessage?) {
        stack.configure(message)
    }
}

final class ToastContentView: UIStackView {
    private let icon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alignment = .center
        spacing = 8
        label.numberOfLines = 2
        label.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 15, weight: .medium))
        label.adjustsFontForContentSizeCategory = true
        icon.preferredSymbolConfiguration = .init(textStyle: .body)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        addArrangedSubview(icon)
        addArrangedSubview(spinner)
        addArrangedSubview(label)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ message: ToastMessage?) {
        let loading = message?.style == .progress
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        spinner.isHidden = !loading
        label.text = message?.text
        icon.isHidden = loading || message == nil
        guard let message else {
            icon.image = nil
            return
        }
        switch message.style {
        case .success:
            icon.image = UIImage(systemName: "checkmark.circle.fill")
            icon.tintColor = .systemGreen
        case .warning:
            icon.image = UIImage(systemName: "exclamationmark.triangle.fill")
            icon.tintColor = .systemOrange
        case .error:
            icon.image = UIImage(systemName: "xmark.circle.fill")
            icon.tintColor = .systemRed
        case .progress: icon.image = nil
        }
    }
}
