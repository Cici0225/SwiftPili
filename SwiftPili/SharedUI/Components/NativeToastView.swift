import UIKit

@MainActor
final class NativeToastView: UIView {
    private let surface = UIVisualEffectView(effect: nil)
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
        // Keep `surface` as a frame-laid-out background leaf with no subviews or
        // Auto Layout constraints back to `self`. Constraining `stack` to
        // `surface.contentView.layoutMarginsGuide` while `surface` uses iOS 26+
        // `UIGlassEffect` + `.capsule()` creates a recursive layout/additive-animation
        // loop during window rotation (`0x8BADF00D` watchdog hang).
        surface.layer.cornerCurve = .continuous
        surface.isUserInteractionEnabled = false
        surface.translatesAutoresizingMaskIntoConstraints = true
        surface.autoresizingMask = []
        addSubview(surface)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        updateSurface()
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateSurface),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil
        )
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: NativeToastView, _: UITraitCollection) in
            view.updateBorderColor()
        }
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
        if #available(iOS 26.0, *) {
            surface.cornerConfiguration = .capsule()
            if reduced {
                surface.effect = nil
                surface.clipsToBounds = true
                surface.backgroundColor = .secondarySystemBackground
                surface.layer.borderWidth = 0.5
                updateBorderColor()
                layer.shadowOpacity = 0.14
            } else {
                if !(surface.effect is UIGlassEffect) {
                    surface.effect = UIGlassEffect(style: .regular)
                }
                surface.clipsToBounds = false
                surface.backgroundColor = .clear
                surface.layer.borderWidth = 0
                layer.shadowOpacity = 0
            }
        } else {
            surface.clipsToBounds = true
            if reduced {
                surface.effect = nil
                surface.backgroundColor = .secondarySystemBackground
            } else {
                surface.effect = UIBlurEffect(style: .systemMaterial)
                surface.backgroundColor = .clear
            }
            surface.layer.borderWidth = 0.5
            updateBorderColor()
            layer.shadowOpacity = 0.14
        }
        if !bounds.isEmpty {
            setNeedsLayout()
        }
    }

    private func updateBorderColor() {
        surface.layer.borderColor = UIColor.label.resolvedColor(with: traitCollection)
            .withAlphaComponent(0.08).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let currentBounds = bounds
        let currentShadowOpacity = layer.shadowOpacity
        guard currentBounds != lastLaidOutBounds || currentShadowOpacity != lastShadowOpacity else { return }
        lastLaidOutBounds = currentBounds
        lastShadowOpacity = currentShadowOpacity
        let radius = currentBounds.height / 2
        UIView.performWithoutAnimation {
            if surface.frame != currentBounds {
                surface.frame = currentBounds
            }
            if #unavailable(iOS 26.0) {
                surface.layer.cornerRadius = radius
            }
        }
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
